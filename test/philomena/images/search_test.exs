defmodule Philomena.Images.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.ImagesFixtures
  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images.Search
  alias Philomena.Images.Image
  alias Philomena.Images.Query
  alias Philomena.ImageHides.ImageHide
  alias PhilomenaQuery.Search, as: SearchClient
  alias PhilomenaQuery.SearchHelpers

  setup do
    SearchClient.clear_index!(Image)
    :ok
  end

  defp sort do
    Search.scope_sort(image_search_scope())
  end

  defp result_ids(definition) do
    definition
    |> Search.execute()
    |> Map.fetch!(:entries)
    |> Enum.map(& &1.id)
  end

  defp hides_image!(image, user) do
    Repo.insert!(%ImageHide{image_id: image.id, user_id: user.id})
  end

  defp seconds_ago(seconds) do
    DateTime.utc_now()
    |> DateTime.add(-seconds, :second)
    |> DateTime.truncate(:second)
  end

  defp hours_ago(hours), do: seconds_ago(hours * 3600)

  describe "default_query/2 and execute/2" do
    test "excludes images created less than three minutes ago from an anonymous viewer" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} = Search.default_query(actor(), image_search_scope())

      refute image.id in result_ids(definition)
    end

    test "includes older images for an anonymous viewer" do
      image = image_fixture(created_at: hours_ago(1))
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} = Search.default_query(actor(), image_search_scope())

      assert image.id in result_ids(definition)
    end

    test "includes recent images for a user who disabled the upload delay" do
      user = confirmed_user_fixture()

      settings =
        user.settings
        |> Ecto.Changeset.change(delay_home_images: false)
        |> Repo.update!()

      user = %{user | settings: settings}
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} = Search.default_query(actor(user), image_search_scope())

      assert image.id in result_ids(definition)
    end

    test "excludes recent images from a user with the default upload delay" do
      user = confirmed_user_fixture()
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} = Search.default_query(actor(user), image_search_scope())

      refute image.id in result_ids(definition)
    end
  end

  describe "deleted/hidden switches" do
    test "an anonymous viewer does not see hidden images by default" do
      image = image_fixture(hidden_from_users: true)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} = Search.query(actor(), image_search_scope(), sort(), %{match_all: %{}})

      refute image.id in result_ids(definition)
    end

    test "an anonymous viewer passing del=1 can see hidden images" do
      image = image_fixture(hidden_from_users: true)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(), image_search_scope(params: %{"del" => "1"}), sort(), %{
          match_all: %{}
        })

      assert image.id in result_ids(definition)
    end

    # NOTE: a viewer who can :hide images (admin here) still has hidden images
    # excluded by default; only del=1/only/deleted reveal them.
    test "an admin does not see hidden images by default" do
      admin = admin_user_fixture()
      image = image_fixture(hidden_from_users: true)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(admin), image_search_scope(), sort(), %{match_all: %{}})

      refute image.id in result_ids(definition)
    end

    test "an admin passing del=1 sees hidden images" do
      admin = admin_user_fixture()
      hidden = image_fixture(hidden_from_users: true)
      visible = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(admin), image_search_scope(params: %{"del" => "1"}), sort(), %{
          match_all: %{}
        })

      ids = result_ids(definition)
      assert hidden.id in ids
      assert visible.id in ids
    end

    test "an admin passing del=only sees only hidden images" do
      admin = admin_user_fixture()
      hidden = image_fixture(hidden_from_users: true)
      visible = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(admin), image_search_scope(params: %{"del" => "only"}), sort(), %{
          match_all: %{}
        })

      ids = result_ids(definition)
      assert hidden.id in ids
      refute visible.id in ids
    end

    # NOTE: del=deleted places the duplicate_id existence check in must_not, so
    # it excludes hidden images that have a duplicate and shows the hidden
    # images that do not - the inverse of "images that have a duplicate".
    test "an admin passing del=deleted sees hidden images without a duplicate" do
      admin = admin_user_fixture()
      original = image_fixture()
      duplicate = image_fixture(hidden_from_users: true, duplicate_id: original.id)
      hidden_non_dupe = image_fixture(hidden_from_users: true)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(admin), image_search_scope(params: %{"del" => "deleted"}), sort(), %{
          match_all: %{}
        })

      ids = result_ids(definition)
      assert hidden_non_dupe.id in ids
      refute duplicate.id in ids
    end

    # A moderator can hide images, so del=1 reveals them.
    test "a moderator passing del=1 sees hidden images" do
      moderator = moderator_user_fixture()
      image = image_fixture(hidden_from_users: true)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(moderator), image_search_scope(params: %{"del" => "1"}), sort(), %{
          match_all: %{}
        })

      assert image.id in result_ids(definition)
    end

    # A moderator can :hide images, so del=only shows only hidden ones.
    test "a moderator passing del=only sees only hidden images" do
      moderator = moderator_user_fixture()
      hidden = image_fixture(hidden_from_users: true)
      visible = image_fixture()
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(moderator), image_search_scope(params: %{"del" => "only"}), sort(), %{
          match_all: %{}
        })

      ids = result_ids(definition)
      assert hidden.id in ids
      refute visible.id in ids
    end

    test "unapproved images are excluded even for an admin passing del=1" do
      admin = admin_user_fixture()
      image = image_fixture(approved: false)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(admin), image_search_scope(params: %{"del" => "1"}), sort(), %{
          match_all: %{}
        })

      refute image.id in result_ids(definition)
    end
  end

  describe "maybe_custom_hide" do
    test "a user's own hidden images are excluded by default" do
      user = confirmed_user_fixture()
      image = image_fixture()
      hides_image!(image, user)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(user), image_search_scope(), sort(), %{match_all: %{}})

      refute image.id in result_ids(definition)
    end

    test "a user's own hidden images are included with hidden=1" do
      user = confirmed_user_fixture()
      image = image_fixture()
      hides_image!(image, user)
      SearchHelpers.reindex_all!(Image)

      {definition, _tags} =
        Search.query(actor(user), image_search_scope(params: %{"hidden" => "1"}), sort(), %{
          match_all: %{}
        })

      assert image.id in result_ids(definition)
    end
  end

  describe "find_consecutive/3" do
    setup do
      {:ok, compiled} = Query.compile("*", user: nil)

      older = image_fixture(first_seen_at: seconds_ago(2 * 86_400))
      newer = image_fixture(first_seen_at: seconds_ago(86_400))
      SearchHelpers.reindex_all!(Image)

      %{compiled: compiled, older: older, newer: newer}
    end

    test "rel=next finds the older image", %{compiled: compiled, older: older, newer: newer} do
      result =
        Search.find_consecutive(
          actor(),
          image_search_scope(params: %{"rel" => "next"}),
          newer,
          compiled
        )

      assert {image, hit} = result
      assert image.id == older.id
      assert is_map(hit)
      assert Map.has_key?(hit, "sort")
    end

    test "rel=prev finds the newer image", %{compiled: compiled, older: older, newer: newer} do
      result =
        Search.find_consecutive(
          actor(),
          image_search_scope(params: %{"rel" => "prev"}),
          older,
          compiled
        )

      assert {image, _hit} = result
      assert image.id == newer.id
    end

    test "returns nil at the end of the sequence", %{compiled: compiled, older: older} do
      assert Search.find_consecutive(
               actor(),
               image_search_scope(params: %{"rel" => "next"}),
               older,
               compiled
             ) ==
               nil
    end

    test "uses a provided cursor for a non-default sort with tied sort values", %{
      compiled: compiled
    } do
      scope = image_search_scope(params: %{"sf" => "score", "sd" => "desc"})
      sort = Search.scope_sort(scope)
      {definition, _tags} = Search.query(actor(), scope, sort, %{match_all: %{}})

      %{entries: [{first, first_hit}, {second, second_hit} | _]} =
        Search.execute(definition, hits: true)

      assert first_hit["sort"] |> hd() == second_hit["sort"] |> hd()

      cursor = Enum.map(first_hit["sort"], &to_string/1)

      navigation_scope =
        image_search_scope(params: %{"sf" => "score", "rel" => "next", "sort" => cursor})

      assert {adjacent, _hit} =
               Search.find_consecutive(actor(), navigation_scope, first, compiled)

      assert adjacent.id == second.id
    end
  end
end
