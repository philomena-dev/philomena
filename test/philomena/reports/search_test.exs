defmodule Philomena.Reports.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.ReportsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Reports
  alias Philomena.Reports.Report
  alias Philomena.Reports.ReportPage
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  @pagination %{page_number: 1, page_size: 25}

  setup do
    Search.clear_index!(Report)
    :ok
  end

  describe "user and staff indexes" do
    test "list_reports/3 returns the assembled default page" do
      report = report_fixture(image_id: image_fixture().id)
      SearchHelpers.reindex_all!(Report)

      assert {:ok, %ReportPage{reports: reports, my_reports: [], system_reports: []},
              _query_changeset} =
               Reports.list_reports(actor(admin_user_fixture()), %{}, @pagination)

      assert report.id in Enum.map(reports.entries, & &1.id)
    end

    test "the search branch empties auxiliary lists and rejects malformed queries" do
      report_fixture(image_id: image_fixture().id)
      SearchHelpers.reindex_all!(Report)
      admin = actor(admin_user_fixture())

      assert {:ok, %ReportPage{reports: reports, my_reports: [], system_reports: []},
              _query_changeset} =
               Reports.list_reports(admin, %{"query" => "*"}, @pagination)

      assert length(reports.entries) == 1

      assert {:error, %Ecto.Changeset{}} =
               Reports.list_reports(admin, %{"query" => "("}, @pagination)

      assert {:error, %Ecto.Changeset{}} =
               Reports.list_reports(admin, %{"query" => ["open:true"]}, @pagination)
    end

    test "user_name_reindex/2 renames the report's related user" do
      target = confirmed_user_fixture()
      report = report_fixture(reported_user_id: target.id)
      SearchHelpers.reindex_all!(Report)
      admin = actor(admin_user_fixture())
      new_name = "Renamed#{target.id}"

      Reports.user_name_reindex(target.name, new_name)

      # The update runs asynchronously in the search engine; poll for up to 5 s.
      assert Enum.any?(1..250, fn _ ->
               Process.sleep(20)
               :ok = Search.refresh_index!(Report)

               {:ok, %ReportPage{reports: reports}, _changeset} =
                 Reports.list_reports(admin, %{"query" => "related:#{new_name}"}, @pagination)

               Enum.map(reports.entries, & &1.id) == [report.id]
             end)
    end
  end
end
