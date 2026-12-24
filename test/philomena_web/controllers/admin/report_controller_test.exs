defmodule PhilomenaWeb.Admin.ReportControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  import Philomena.ReportsFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.BadgesFixtures

  describe "GET /admin/reports authorization" do
    test "redirects anonymous users to login", %{conn: conn} do
      conn = get(conn, ~p"/admin/reports")
      assert redirected_to(conn) == ~p"/sessions/new"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "must log in"
    end

    test "rejects a regular user", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      conn = get(conn, ~p"/admin/reports")
      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
    end
  end

  describe "GET /admin/reports/:id (show) authorization" do
    setup do
      %{report: open_report_fixture()}
    end

    test "redirects anonymous users to login", %{conn: conn, report: report} do
      conn = get(conn, ~p"/admin/reports/#{report}")
      assert redirected_to(conn) == ~p"/sessions/new"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "must log in"
    end

    test "rejects a regular user", %{conn: conn, report: report} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      conn = get(conn, ~p"/admin/reports/#{report}")
      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
    end

    test "allows a moderator", %{conn: conn, report: report} do
      %{conn: conn} = register_and_log_in_moderator(%{conn: conn})
      conn = get(conn, ~p"/admin/reports/#{report}")
      response = html_response(conn, 200)
      assert response =~ "Showing Report"
      assert response =~ report.reason
    end
  end

  describe "GET /admin/reports/:id (show) with a signed-in reporter" do
    setup [:register_and_log_in_admin]

    test "renders the reporter's name and badges", %{conn: conn, user: admin} do
      reporter = user_fixture()
      badge = badge_fixture()
      badge_award_fixture(admin, reporter, badge)

      image = image_fixture()
      report = report_fixture(reporter, %{}, image_id: image.id)

      conn = get(conn, ~p"/admin/reports/#{report}")
      response = html_response(conn, 200)
      assert response =~ "Showing Report"
      assert response =~ reporter.name
      assert response =~ badge.title
    end
  end

  test "the show page offers reopen only for a closed report", %{conn: conn} do
    %{conn: conn, user: moderator} = register_and_log_in_moderator(%{conn: conn})
    report = open_report_fixture()
    refute conn |> get(~p"/admin/reports/#{report}") |> html_response(200) =~ "Reopen"

    {:ok, _} =
      Philomena.Reports.create_report_close(
        Philomena.AttributionFixtures.actor(moderator),
        report.id
      )

    response = conn |> get(~p"/admin/reports/#{report}") |> html_response(200)
    assert response =~ "Reopen"
    assert response =~ ~p"/admin/reports/#{report}/close"
  end

  describe "orphaned report rendering" do
    setup [:register_and_log_in_admin]

    test "the show page renders the permanently-destroyed fallback", %{conn: conn} do
      report = orphan_report_fixture()

      conn = get(conn, ~p"/admin/reports/#{report}")
      response = html_response(conn, 200)
      assert response =~ "Showing Report"
      assert response =~ "Reported item permanently destroyed."
    end
  end

  describe "GET /admin/reports/:id (show) failure paths" do
    setup [:register_and_log_in_admin]

    # NOTE: an unknown id loads nil; an admin is authorized on the nil load, so
    # :show returns not_found.
    test "redirects for an unknown report id", %{conn: conn} do
      conn = get(conn, ~p"/admin/reports/#{0}")
      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end

    # NOTE: a non-integer report id short-circuits to NotFoundPlug via the
    # central IntegerId guard.
    test "redirects with the not-found flash for a non-integer report id", %{conn: conn} do
      conn = get(conn, ~p"/admin/reports/not-an-integer")
      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end
  end
end
