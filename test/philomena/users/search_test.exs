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

  setup do
    Search.clear_index!(User)
    :ok
  end

  describe "cleanup_unconfirmed!/1" do
    test "removes only unconfirmed users older than seven days from the database and search" do
      now = DateTime.utc_now(:second)
      cutoff = DateTime.add(now, -7, :day)
      older = DateTime.add(cutoff, -1, :second)

      expired = user_fixture() |> change(created_at: older) |> Repo.update!()
      confirmed = confirmed_user_fixture() |> change(created_at: older) |> Repo.update!()
      at_cutoff = user_fixture() |> change(created_at: cutoff) |> Repo.update!()
      recent = user_fixture()
      SearchHelpers.reindex_all!(User)

      assert Users.cleanup_unconfirmed!(now) == [expired.id]
      refute Repo.get(User, expired.id)
      assert Repo.get(User, confirmed.id)
      assert Repo.get(User, at_cutoff.id)
      assert Repo.get(User, recent.id)

      Search.refresh_index!(User)
      hits = Search.search(User, %{query: %{match_all: %{}}, sort: ["id"]})["hits"]["hits"]
      assert Enum.map(hits, & &1["_source"]["id"]) == [confirmed.id, at_cutoff.id, recent.id]

      assert Users.cleanup_unconfirmed!(now) == []
    end
  end

  describe "query_users/3" do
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
