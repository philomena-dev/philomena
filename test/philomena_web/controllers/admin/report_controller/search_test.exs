defmodule PhilomenaWeb.Admin.ReportController.SearchTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Philomena.ReportsFixtures

  alias Philomena.Reports.Report
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  setup do
    Search.clear_index!(Report)
    :ok
  end

  describe "GET /admin/reports authorization" do
    test "allows a moderator", %{conn: conn} do
      %{conn: conn} = register_and_log_in_moderator(%{conn: conn})
      conn = get(conn, ~p"/admin/reports")
      assert html_response(conn, 200) =~ "Reports"
    end

    test "allows an admin", %{conn: conn} do
      %{conn: conn} = register_and_log_in_admin(%{conn: conn})
      conn = get(conn, ~p"/admin/reports")
      assert html_response(conn, 200) =~ "Reports"
    end
  end

  describe "GET /admin/reports (index) content" do
    setup [:register_and_log_in_admin]

    test "an empty rq parameter uses the default report query", %{conn: conn} do
      report = open_report_fixture()
      SearchHelpers.reindex_all!(Report)

      conn = get(conn, ~p"/admin/reports?rq=")

      assert html_response(conn, 200) =~ report.reason
    end

    test "renders the empty index", %{conn: conn} do
      conn = get(conn, ~p"/admin/reports")
      response = html_response(conn, 200)
      assert response =~ "Admin - Reports - Derpibooru"
      assert response =~ "We couldn't find any reports for you, sorry!"
    end

    test "lists an open report in the default view", %{conn: conn} do
      report = open_report_fixture()
      SearchHelpers.reindex_all!(Report)

      conn = get(conn, ~p"/admin/reports")
      response = html_response(conn, 200)
      assert response =~ report.reason
    end

    test "supports the rq search branch", %{conn: conn} do
      report = open_report_fixture()
      SearchHelpers.reindex_all!(Report)

      conn = get(conn, ~p"/admin/reports?#{[rq: [query: "open:true"]]}")
      response = html_response(conn, 200)
      assert response =~ report.reason
    end

    test "offers reopen for closed reports", %{conn: conn, user: admin} do
      report = open_report_fixture()

      {:ok, _} =
        Philomena.Reports.create_report_close(
          Philomena.AttributionFixtures.actor(admin),
          report.id
        )

      SearchHelpers.reindex_all!(Report)

      response =
        conn |> get(~p"/admin/reports?#{[rq: [query: "open:false"]]}") |> html_response(200)

      assert response =~ "Reopen"
      assert response =~ ~p"/admin/reports/#{report}/close"
    end
  end

  describe "orphaned report rendering" do
    setup [:register_and_log_in_admin]

    test "the index renders an orphaned report without crashing", %{conn: conn} do
      report = orphan_report_fixture()
      SearchHelpers.reindex_all!(Report)

      conn = get(conn, ~p"/admin/reports")
      response = html_response(conn, 200)
      assert response =~ report.reason
      assert response =~ "Reported item permanently destroyed."
    end
  end
end
