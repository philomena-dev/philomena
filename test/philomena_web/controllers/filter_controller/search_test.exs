defmodule PhilomenaWeb.FilterController.SearchTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Philomena.FiltersFixtures
  import Philomena.UsersFixtures

  alias Philomena.Filters.Filter
  alias Philomena.Repo
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  setup do
    Search.clear_index!(Filter)
    :ok
  end

  describe "GET /filters" do
    test "with fq searches the filter index", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      mine = filter_fixture(user)
      _other = filter_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Filter)

      response = html_response(get(conn, ~p"/filters?#{[fq: "name:#{mine.name}"]}"), 200)

      # (the fq value is echoed in the search box, so assert the result link)
      assert response =~ "href=\"/filters/#{mine.id}\""
    end

    test "with fq does not return other users' private filters", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      other = filter_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Filter)

      response = html_response(get(conn, ~p"/filters?#{[fq: "name:#{other.name}"]}"), 200)

      refute response =~ "href=\"/filters/#{other.id}\""
    end
  end

  describe "DELETE /filters/:id" do
    test "deletes the filter and redirects to the index", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      filter = filter_fixture(user)

      conn = delete(conn, ~p"/filters/#{filter}")

      assert redirected_to(conn) == ~p"/filters"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Filter deleted successfully."
      refute Repo.get(Filter, filter.id)
    end
  end
end
