defmodule PhilomenaWeb.Api.Json.Search.InvalidQueryTest do
  use PhilomenaWeb.ConnCase, async: true

  describe "GET /api/v1/json/search/comments" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/comments?q=)")

      assert json_response(conn, 400) == %{"error" => "Imbalanced parentheses."}
    end
  end

  describe "GET /api/v1/json/search/filters" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/filters?q=)")

      assert json_response(conn, 400) == %{"error" => "Imbalanced parentheses."}
    end
  end

  describe "GET /api/v1/json/search/galleries" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/galleries?q=)")

      assert json_response(conn, 400) == %{"error" => "Imbalanced parentheses."}
    end
  end

  describe "GET /api/v1/json/search/images" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/images?q=)")

      assert json_response(conn, 400) == %{"error" => "Imbalanced parentheses."}
    end
  end

  describe "GET /api/v1/json/search/posts" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/posts?q=)")

      assert json_response(conn, 400) == %{"error" => "Imbalanced parentheses."}
    end
  end

  describe "GET /api/v1/json/search/tags" do
    test "returns 400 with a JSON error for an unparsable query", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/json/search/tags?q=)")

      assert json_response(conn, 400) == %{"error" => "is invalid: Imbalanced parentheses."}
    end
  end
end
