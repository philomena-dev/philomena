defmodule PhilomenaWeb.Admin.UserController.SearchTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Philomena.UsersFixtures

  alias Philomena.Users.User
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  setup do
    Search.clear_index!(User)
    :ok
  end

  describe "GET /admin/users authorization" do
    test "allows a moderator, who may add artist links", %{conn: conn} do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)
      %{conn: conn} = register_and_log_in_moderator(%{conn: conn})

      conn = get(conn, ~p"/admin/users")

      assert html_response(conn, 200) =~ ~p"/profiles/#{target}/artist_links/new"
    end

    test "allows an admin", %{conn: conn} do
      %{conn: conn} = register_and_log_in_admin(%{conn: conn})
      conn = get(conn, ~p"/admin/users")
      assert html_response(conn, 200) =~ "Users"
    end
  end

  describe "GET /admin/users (index) content" do
    setup [:register_and_log_in_admin]

    test "an empty uq parameter uses the default user query", %{conn: conn} do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      conn = get(conn, ~p"/admin/users?uq=")

      assert html_response(conn, 200) =~ target.name
    end

    test "lists a user in the default (\"*\") view", %{conn: conn} do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      conn = get(conn, ~p"/admin/users")
      response = html_response(conn, 200)
      assert response =~ "Admin - Users - Derpibooru"
      assert response =~ target.name
    end

    test "filters by user", %{conn: conn} do
      target = confirmed_user_fixture()
      SearchHelpers.reindex_all!(User)

      conn = get(conn, ~p"/admin/users?#{[uq: [query: "name:#{target.name}"]]}")
      response = html_response(conn, 200)
      assert response =~ target.name
    end
  end
end
