defmodule PhilomenaWeb.Autocomplete.TagControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  describe "GET /autocomplete/tags (v1, default)" do
    test "returns an empty list when the term is missing", %{conn: conn} do
      conn = get(conn, ~p"/autocomplete/tags")

      assert json_response(conn, 200) == []
    end
  end

  describe "GET /autocomplete/tags (v2)" do
    test "returns a 422 for a too-short term", %{conn: conn} do
      conn = get(conn, ~p"/autocomplete/tags?vsn=2&term=sa")

      assert json_response(conn, 422) == %{
               "error" => "Term is too short, must be at least 3 characters"
             }
    end

    test "returns a 422 when the term is missing", %{conn: conn} do
      conn = get(conn, ~p"/autocomplete/tags?vsn=2")

      assert json_response(conn, 422) == %{"error" => "Term is missing"}
    end

    test "returns a 422 for an out-of-range limit", %{conn: conn} do
      conn = get(conn, ~p"/autocomplete/tags?vsn=2&term=saf&limit=999")

      assert json_response(conn, 422) == %{
               "error" => "Limit must be an integer between 1 and 10"
             }
    end
  end
end
