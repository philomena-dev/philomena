defmodule Philomena.SourceChanges do
  @moduledoc """
  Source URL edit history for images and attributed identities.

  This context resolves and authorizes image, user, IP, and fingerprint targets
  before querying history. Image histories follow image visibility; user
  histories require detailed-profile access; IP and fingerprint histories
  require the shared identity-metadata permission.
  """

  import Ecto.Query, warn: false
  import Philomena.Query.Unnest
  import Philomena.Authorization, only: [authorize: 3, verify_write_access: 1]

  alias Philomena.Repo
  alias Philomena.Attribution.Actor
  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Multi
  alias Philomena.SourceChanges.SourceChange
  alias Philomena.SourceChanges.SourceChangeSource
  alias Philomena.SourceChanges.QueryBuilder
  alias Philomena.SourceChanges.QueryForm
  alias Philomena.SourceChanges.SourceChangePage
  alias Philomena.UserFingerprints
  alias Philomena.Users
  alias Philomena.Users.User
  alias Philomena.Loader
  alias PhilomenaQuery.Batch
  alias PhilomenaQuery.IpMask

  @preloads [:user, :source_change_sources, image: [:user, :sources, tags: :aliases]]

  defp source_change_source_rows(source_change, sources, added) do
    Enum.map(sources, &%{source_change_id: source_change.id, source_url: &1, added: added})
  end

  defp cast_ip(ip) do
    case EctoNetwork.INET.cast(ip) do
      {:ok, ip} ->
        {:ok, ip}

      _error ->
        {:error, :not_found}
    end
  end

  defp cast_fingerprint(fingerprint) when is_binary(fingerprint) do
    fingerprint =
      fingerprint
      |> String.trim()
      |> String.downcase()

    if UserFingerprints.valid_format?(fingerprint) do
      {:ok, fingerprint}
    else
      {:error, :not_found}
    end
  end

  defp cast_fingerprint(_fingerprint), do: {:error, :not_found}

  @doc """
  Counts the history rows for an already-loaded image.

  This composition service is used after Images has authorized and
  updated the image, so it does not resolve or authorize a raw locator itself.

  ## Examples

      iex> count_for_image(image)
      3

  """
  @spec count_for_image(Image.t()) :: non_neg_integer()
  def count_for_image(%Image{id: image_id}) do
    SourceChange
    |> where(image_id: ^image_id)
    |> Repo.aggregate(:count)
  end

  @doc """
  Builds a lateral query that counts source changes for the image in the
  parent query.

  The returned query expects an `:image` parent binding and is intended for
  use with `Ecto.Query.subquery/1`.

  ## Examples

      iex> SourceChanges.count_query()
      #Ecto.Query<...>

  """
  @spec count_query() :: Ecto.Query.t()
  def count_query do
    SourceChange
    |> where(image_id: parent_as(:image).id)
    |> select(%{count: count()})
  end

  @doc """
  Loads a page of source changes for the image named by `image_id`.

  Images owns target loading and `:show` authorization. Malformed and absent
  IDs are not found; an existing image hidden from the actor is unauthorized.
  Entries are newest first with their users, images and all changed URLs
  preloaded. An addition or removal filter selects whole edits.

  ## Examples

      iex> list_image_source_changes(actor, "42", %{}, page: 1, page_size: 25)
      {:ok, %SourceChangePage{target: %Image{}, source_changes: %Scrivener.Page{}}, changeset}

      iex> list_image_source_changes(actor, "missing", %{}, page: 1, page_size: 25)
      {:error, :not_found}

  """
  @spec list_image_source_changes(
          Actor.t(),
          Philomena.IntegerId.integer_id(),
          map(),
          Repo.pagination_params()
        ) ::
          {:ok, SourceChangePage.t(), Ecto.Changeset.t()}
          | {:error, :unauthorized | :not_found | Ecto.Changeset.t()}
  def list_image_source_changes(%Actor{} = actor, image_id, params, pagination) do
    with {:ok, image} <- Images.load_visible_image(actor, image_id),
         {:ok, query, query_form} <- QueryBuilder.build_query(params) do
      source_changes =
        query
        |> where(image_id: ^image.id)
        |> preload(^@preloads)
        |> Repo.paginate(pagination)

      page = %SourceChangePage{target: image, source_changes: source_changes}

      {:ok, page, QueryForm.changeset(query_form)}
    end
  end

  @doc """
  Loads a page of source changes attributed to the user named by `slug`.

  The profile is loaded following `Users.load_profile/3`. No history or count query
  runs for a forbidden target. Changes to the user's own anonymous uploads are
  excluded. `params` may include an `added` filter (`true`/`"1"` for additions,
  `false`/`"0"` for removals). `image_count` counts the distinct images
  represented by the same filtered history query. The successful result includes
  the normalized query changeset.

  ## Examples

      iex> list_user_source_changes(moderator, "artist", %{}, page: 1, page_size: 25)
      {:ok, %SourceChangePage{target: %User{}, image_count: 3}, changeset}

      iex> list_user_source_changes(moderator, "missing", %{}, page: 1, page_size: 25)
      {:error, :not_found}

  """
  @spec list_user_source_changes(Actor.t(), String.t(), map(), Repo.pagination_params()) ::
          {:ok, SourceChangePage.t(), Ecto.Changeset.t()}
          | {:error, :unauthorized | :not_found | Ecto.Changeset.t()}
  def list_user_source_changes(%Actor{} = actor, slug, params, pagination) do
    with {:ok, user} <- Users.load_profile(actor, slug),
         :ok <- authorize(actor, :show, user),
         {:ok, query, query_form} <- QueryBuilder.build_query(params) do
      query =
        query
        |> join(:inner, [source_change], _ in assoc(source_change, :image))
        |> where(
          [source_change, image],
          source_change.user_id == ^user.id and
            not (image.user_id == ^user.id and image.anonymous == true)
        )

      source_changes =
        query
        |> preload(^@preloads)
        |> Repo.paginate(pagination)

      image_count =
        query
        |> exclude(:order_by)
        |> select([_source_change, image], count(image.id, :distinct))
        |> Repo.one()

      page = %SourceChangePage{
        target: user,
        source_changes: source_changes,
        image_count: image_count
      }

      {:ok, page, QueryForm.changeset(query_form)}
    end
  end

  @doc """
  Loads a page of source changes attributed to `ip` or a requested subnet.

  The address is parsed before the identity-metadata permission is checked, so
  malformed addresses are always not found. Valid addresses with no history
  return an empty page. `params["mask"]` selects the queried subnet. `params`
  may include an `added` filter (`true`/`"1"` for additions, `false`/`"0"` for
  removals). The result target is the canonical address and `range` is the
  actual masked range.

  The successful result includes the normalized query changeset.

  ## Examples

      iex> list_ip_source_changes(moderator, "203.0.113.5", %{}, page: 1, page_size: 25)
      {:ok, %SourceChangePage{target: %Postgrex.INET{}, range: %Postgrex.INET{}}, changeset}

      iex> list_ip_source_changes(moderator, "not-an-ip", %{}, page: 1, page_size: 25)
      {:error, :not_found}

  """
  @spec list_ip_source_changes(Actor.t(), String.t(), map(), Repo.pagination_params()) ::
          {:ok, SourceChangePage.t(), Ecto.Changeset.t()}
          | {:error, :unauthorized | :not_found | Ecto.Changeset.t()}
  def list_ip_source_changes(%Actor{} = actor, ip, params, pagination) do
    with {:ok, ip} <- cast_ip(ip),
         :ok <- authorize(actor, :show, :identity_metadata),
         {:ok, query, query_form} <- QueryBuilder.build_query(params) do
      range = IpMask.parse_mask(ip, params)

      source_changes =
        query
        |> where(fragment("? >>= ip", ^range))
        |> preload(^@preloads)
        |> Repo.paginate(pagination)

      page = %SourceChangePage{target: ip, range: range, source_changes: source_changes}

      {:ok, page, QueryForm.changeset(query_form)}
    end
  end

  @doc """
  Loads a page of source changes attributed to a browser `fingerprint`.

  The value is trimmed, lowercased, and validated with UserFingerprints before
  the identity-metadata permission is checked. Malformed values are always not
  found. A valid fingerprint with no history returns an empty page.

  `params` may include an `added` filter (`true`/`"1"` for additions, `false`/
  `"0"` for removals). The successful result includes the normalized query
  changeset.

  ## Examples

      iex> list_fingerprint_source_changes(moderator, "c123", %{}, page: 1, page_size: 25)
      {:ok, %SourceChangePage{target: "c123"}, changeset}

      iex> list_fingerprint_source_changes(moderator, "invalid", %{}, page: 1, page_size: 25)
      {:error, :not_found}

  """
  @spec list_fingerprint_source_changes(Actor.t(), String.t(), map(), Repo.pagination_params()) ::
          {:ok, SourceChangePage.t(), Ecto.Changeset.t()}
          | {:error, :unauthorized | :not_found | Ecto.Changeset.t()}
  def list_fingerprint_source_changes(%Actor{} = actor, fingerprint, params, pagination) do
    with {:ok, fingerprint} <- cast_fingerprint(fingerprint),
         :ok <- authorize(actor, :show, :identity_metadata),
         {:ok, query, query_form} <- QueryBuilder.build_query(params) do
      source_changes =
        query
        |> where(fingerprint: ^fingerprint)
        |> preload(^@preloads)
        |> Repo.paginate(pagination)

      page = %SourceChangePage{target: fingerprint, source_changes: source_changes}

      {:ok, page, QueryForm.changeset(query_form)}
    end
  end

  @doc """
  Replaces attribution data on a user's source change history in batches.
  """
  @spec wipe_user_attribution!(integer(), term(), String.t()) :: :ok
  def wipe_user_attribution!(user_id, ip, fingerprint) do
    SourceChange
    |> where(user_id: ^user_id)
    |> Batch.query_batches()
    |> Enum.each(&Repo.update_all(&1, set: [ip: ip, fingerprint: fingerprint]))

    :ok
  end

  @doc """
  Deletes one source change while undoing the change to its image.

  This action removes the history entirely and does not create a new source
  change row, so erased source URLs will not be visible in history.

  ## Examples

      iex> erase_source_change(actor, source_change_id)
      {:ok, %SourceChange{}}

  """
  @spec erase_source_change(Actor.t(), Loader.integer_id()) ::
          {:ok, SourceChange.t()}
          | {:error, :ban | :unauthorized | :not_found | Ecto.Changeset.t()}
  def erase_source_change(%Actor{} = actor, source_change_id) do
    with :ok <- verify_write_access(actor),
         :ok <- authorize(actor, :erase, %User{}),
         {:ok, id} <- Loader.parse_id(source_change_id) do
      image_id_query =
        SourceChange
        |> where(id: ^id)
        |> select([c], c.image_id)

      image_query =
        Image
        |> where([i], i.id in subquery(image_id_query))
        |> preload(:sources)

      Multi.new()
      |> Multi.lock_one(:locked_image, image_query)
      |> Multi.lock_one(:locked_change, fn %{locked_image: image} ->
        SourceChange
        |> where(id: ^id, image_id: ^image.id)
        |> preload(:source_change_sources)
      end)
      |> Images.put_revert_source_change(:locked_change)
      |> Multi.delete(:source_change, fn %{locked_change: change} -> change end)
      |> Multi.transact()
      |> case do
        {:ok, %{source_change: %SourceChange{} = source_change}} ->
          {:ok, source_change}

        {:error, step, :not_found, _changes} when step in [:locked_image, :locked_change] ->
          {:error, :not_found}

        {:error, :image, changeset, _changes} ->
          {:error, changeset}
      end
    end
  end

  @doc """
  Removes canceling addition/removal pairs from a locked image's source
  history, as a workflow step.

  Pairs are matched newest to oldest to preserve original attribution.
  Unmatched changes and the image's current state are preserved.
  """
  @spec put_squash_source_changes(Multi.t(), Loader.integer_id()) :: Multi.t()
  def put_squash_source_changes(%Multi{} = multi, image_id) do
    multi
    |> Multi.all(
      {image_id, :history},
      SourceChangeSource
      |> join(:inner, [entry], change in assoc(entry, :source_change))
      |> where([entry, change], change.image_id == ^image_id)
      |> order_by([entry, change], desc: change.created_at, desc: change.id)
      |> select([entry], %{id: entry.source_change_id, key: entry.source_url, added: entry.added})
    )
    |> Multi.delete_all({:deleted, image_id}, fn %{{^image_id, :history} => history} ->
      # This logic intentionally matches TagChanges.put_squash_tag_changes/2.
      {_pending, ids} =
        Enum.reduce(history, {%{}, []}, fn entry, {pending, ids} ->
          case Map.get(pending, entry.key, []) do
            [previous | rest] when previous.added != entry.added ->
              {Map.put(pending, entry.key, rest),
               [{entry.id, entry.key}, {previous.id, entry.key} | ids]}

            entries ->
              {Map.put(pending, entry.key, [entry | entries]), ids}
          end
        end)

      from entry in SourceChangeSource,
        join: pair in unnest(ids, source_change_id: :integer, source_url: :string),
        on:
          entry.source_change_id == pair.source_change_id and entry.source_url == pair.source_url
    end)
    |> Multi.delete_all(
      {:empty_source_changes, image_id},
      SourceChange
      |> from(as: :source_change)
      |> where([source_change], source_change.image_id == ^image_id)
      |> where(
        not exists(where(SourceChangeSource, source_change_id: parent_as(:source_change).id))
      )
    )
  end

  @doc """
  Records the URLs added and removed by one image edit in a single batch.
  An edit with no effective changes leaves no history.

  ## Examples

      iex> put_record_image_changes(multi, actor)
      %Philomena.Multi{}

  """
  @spec put_record_image_changes(Multi.t(), Actor.t(), Multi.name()) :: Multi.t()
  def put_record_image_changes(%Multi{} = multi, %Actor{} = actor, image_step \\ :image) do
    Multi.merge(multi, fn
      %{^image_step => %{added_sources: [], removed_sources: []}} ->
        Multi.new()

      %{^image_step => image} ->
        change = %SourceChange{
          image_id: image.id,
          user_id: actor.user && actor.user.id,
          ip: actor.ip,
          fingerprint: actor.fingerprint
        }

        Multi.new()
        |> Multi.insert(:source_change, change)
        |> Multi.run(:source_changes, fn repo, %{source_change: source_change} ->
          {added_count, nil} =
            repo.insert_all(
              SourceChangeSource,
              source_change_source_rows(source_change, image.added_sources, true)
            )

          {removed_count, nil} =
            repo.insert_all(
              SourceChangeSource,
              source_change_source_rows(source_change, image.removed_sources, false)
            )

          {:ok, {added_count, removed_count}}
        end)
    end)
  end
end
