defmodule Philomena.Users.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Users
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers
  alias Philomena.Users.User

  @pagination %{page_number: 1, page_size: 25}

  describe "query_users/3" do
    setup do
      Search.clear_index!(User)
      :ok
    end

    test "a moderator sees a user in the default view" do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      assert {:ok, page, _changeset} =
               Users.query_users(actor(moderator_user_fixture()), %{}, @pagination)

      assert target.id in Enum.map(page.entries, & &1.id)
    end

    test "an admin sees a user in the default view" do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      assert {:ok, page, _changeset} =
               Users.query_users(actor(admin_user_fixture()), %{}, @pagination)

      assert target.id in Enum.map(page.entries, & &1.id)
    end

    test "a blank query searches everything" do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      assert {:ok, page, _changeset} =
               Users.query_users(actor(admin_user_fixture()), %{"query" => ""}, @pagination)

      assert target.id in Enum.map(page.entries, & &1.id)
    end

    test "the query param filters by name" do
      target = confirmed_user_fixture(%{name: "search_target_needle"})
      _other = confirmed_user_fixture(%{name: "search_other_haystack"})
      SearchHelpers.reindex_all!(User)

      assert {:ok, page, _changeset} =
               Users.query_users(
                 actor(admin_user_fixture()),
                 %{"query" => "name:search_target_needle"},
                 @pagination
               )

      assert target.id in Enum.map(page.entries, & &1.id)
    end
  end
end
