defmodule Philomena.Files do
  @moduledoc """
  Tracks staged uploads until they are committed or pruned.
  """

  import Ecto.Query

  alias Philomena.Files.Temporary
  alias Philomena.Multi
  alias Philomena.Repo

  alias PhilomenaMedia.Objects
  alias PhilomenaMedia.Upload

  defp lock_temporary(temporary) do
    Temporary
    |> where([t], t.id == ^temporary.id)
    |> where([t], t.state != "pruning")
  end

  defp storage_key(schema, file_root, field) do
    if relative_storage_key = Map.fetch!(schema, field) do
      Path.join(file_root, relative_storage_key)
    end
  end

  defp create_temporary(schema, %Upload{} = file, file_root, field, content_type_field) do
    content_type = Map.fetch!(schema, content_type_field)
    storage_key = storage_key(schema, file_root, field)

    with {:ok, %Temporary{} = temporary} <-
           %Temporary{}
           |> Temporary.changeset(%{storage_key: storage_key})
           |> Repo.insert(),
         :ok <- Objects.put(temporary.storage_key, file.path, content_type) do
      {:ok, temporary}
    else
      _ ->
        :error
    end
  end

  @doc """
  Creates a temporary staging media upload under its final storage key.

  Invalid uploads and storage backend errors return a changeset for the original form.

  This is an internal composition API for owning contexts that manipulate files.

      iex> stage_upload(changeset, upload, "badges", :image, :image_mime_type)
      {:ok, %Ecto.Changeset{}, %Temporary{}}

  """
  @spec stage_upload(Ecto.Changeset.t(), Upload.t(), String.t(), atom(), atom()) ::
          {:ok, Ecto.Changeset.t(), Temporary.t()} | {:error, Ecto.Changeset.t()}
  def stage_upload(changeset, file, file_root, field, content_type_field) do
    with {:ok, schema} <- Ecto.Changeset.apply_action(changeset, :create),
         {:ok, temporary} <- create_temporary(schema, file, file_root, field, content_type_field) do
      {:ok, changeset, temporary}
    else
      {:error, changeset} ->
        {:error, changeset}

      :error ->
        {:error, Ecto.Changeset.add_error(changeset, field, "could not be uploaded")}
    end
  end

  @doc """
  Marks a temporary file as attached. Attached temporaries are ready for consumption
  by a task and are not automatically pruned.

  This is an internal composition API for owning contexts that manipulate files.

  ## Examples

      iex> put_attach_temporary(multi, temporary)
      %Multi{}

  """
  @spec put_attach_temporary(Multi.t(), Temporary.t(), Multi.name()) :: Multi.t()
  def put_attach_temporary(%Multi{} = multi, %Temporary{} = temporary, step \\ :attach) do
    multi
    |> Multi.lock_one({:lock_temporary, step}, lock_temporary(temporary))
    |> Multi.update(step, fn %{{:lock_temporary, ^step} => temporary} ->
      Temporary.attach_changeset(temporary)
    end)
  end

  @doc """
  Commits a file that was previously temporary. On commit, the file will no longer be
  considered for automatic pruning.

  This is an internal composition API for owning contexts that manipulate files.

  ## Examples

      iex> put_commit_temporary(multi, temporary)
      %Multi{}

  """
  @spec put_commit_temporary(Multi.t(), Temporary.t(), Multi.name()) :: Multi.t()
  def put_commit_temporary(%Multi{} = multi, %Temporary{} = temporary, step \\ :commit) do
    multi
    |> Multi.lock_one({:lock_temporary, step}, lock_temporary(temporary))
    |> Multi.delete(step, fn %{{:lock_temporary, ^step} => temporary} ->
      temporary
    end)
  end

  @doc """
  Removes an uploaded file durably as an effect of the Multi's transaction.
  The storage key is produced from the file root and the schema struct from `step`.

  Records a temporary file entry to ensure deletion still occurs if any storage
  backend fails, then attempts to remove the file when the transaction commits.

  This is an internal composition API for owning contexts that manipulate files.

  ## Examples

      iex> put_remove_file(multi, :locked_badge, badge_file_root(), :image)
      %Multi{}

  """
  @spec put_remove_file(Multi.t(), Multi.name(), String.t(), atom()) :: Multi.t()
  def put_remove_file(%Multi{} = multi, step, file_root, field) do
    multi
    |> Multi.run({:temporary, step}, fn _repo, %{^step => schema} ->
      if storage_key = storage_key(schema, file_root, field) do
        %Temporary{}
        |> Temporary.changeset(%{storage_key: storage_key})
        |> Repo.insert(on_conflict: :nothing)
      else
        {:ok, nil}
      end
    end)
    |> Multi.on_commit(fn %{^step => schema} ->
      if storage_key = storage_key(schema, file_root, field) do
        Objects.delete(storage_key)
      end
    end)
  end

  @doc """
  Removes unattached temporary files older than one hour. If any backend
  fails, raises and keeps the claimed keys for the next cleanup.

  This is an operational service which prunes the contents of object storage.

  ## Examples

      iex> prune_temporaries!()
      :ok

  """
  @spec prune_temporaries!() :: :ok
  def prune_temporaries! do
    {_count, keys} =
      Temporary
      |> where([t], t.created_at < ago(1, "hour"))
      |> where([t], t.state in ["orphan", "pruning"])
      |> select([t], t.storage_key)
      |> Repo.update_all(set: [state: "pruning"])

    :ok = Objects.delete_multiple(keys)

    {_count, nil} =
      Temporary
      |> where([t], t.storage_key in ^keys)
      |> where([t], t.state == "pruning")
      |> Repo.delete_all()

    :ok
  end
end
