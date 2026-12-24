defmodule Philomena.Filters.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.FiltersFixtures
  import Philomena.UsersFixtures

  alias Philomena.Filters
  alias Philomena.Filters.Filter
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  @pagination %{page_number: 1, page_size: 25}

  setup do
    Search.clear_index!(Filter)
    :ok
  end

  describe "query_filters/3" do
    test "an anonymous viewer finds public and system filters but not private ones" do
      public = filter_fixture(confirmed_user_fixture(), %{public: true})
      private = filter_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Filter)

      assert {:ok, page} = Filters.query_filters(actor(), "*", @pagination)

      ids = Enum.map(page.entries, & &1.id)
      assert public.id in ids
      refute private.id in ids
    end

    test "a signed-in user additionally finds their own private filters" do
      user = confirmed_user_fixture()
      mine = filter_fixture(user)
      theirs = filter_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Filter)

      assert {:ok, page} = Filters.query_filters(actor(user), "*", @pagination)

      ids = Enum.map(page.entries, & &1.id)
      assert mine.id in ids
      refute theirs.id in ids
    end

    test "a moderator finds private filters consistently with their show grant" do
      moderator = moderator_user_fixture()
      theirs = filter_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Filter)

      assert {:ok, page} = Filters.query_filters(actor(moderator), "*", @pagination)
      assert theirs.id in Enum.map(page.entries, & &1.id)
    end

    test "restricting the query to a name finds that filter" do
      user = confirmed_user_fixture()
      mine = filter_fixture(user)
      SearchHelpers.reindex_all!(Filter)

      assert {:ok, page} = Filters.query_filters(actor(user), "name:#{mine.name}", @pagination)
      assert mine.id in Enum.map(page.entries, & &1.id)
    end
  end

  describe "indexing services" do
    test "perform_reindex/2 makes the matching filter searchable" do
      filter = filter_fixture(confirmed_user_fixture(), %{public: true})

      assert :ok = Filters.perform_reindex(:id, [filter.id])
      :ok = Search.refresh_index!(Filter)
      assert {:ok, page} = Filters.query_filters(actor(), "name:#{filter.name}", @pagination)
      assert filter.id in Enum.map(page.entries, & &1.id)
    end
  end

  describe "delete_filter/2" do
    test "the owner deletes their filter" do
      user = confirmed_user_fixture()
      filter = filter_fixture(user)

      assert {:ok, %Filter{} = deleted} = Filters.delete_filter(actor(user), "#{filter.id}")
      assert deleted.id == filter.id
      assert Repo.reload(filter) == nil
    end
  end
end
