defmodule PhilomenaWeb.DocumentationControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  describe "GET /documentation/:id" do
    test "starts the API reference at Parameters", %{conn: conn} do
      response = conn |> get(~p"/documentation/api") |> html_response(200)

      assert response =~ "<h1>API</h1>"
      assert response =~ ~s(id="parameters")
      assert response =~ ~s(id="oembed-response")
      assert response =~ ~s(href="/api/v1/json/images/1")
      refute response =~ "Licensing"
      refute response =~ "Rate Limits"
      refute response =~ "Revision history"
    end

    test "lists shortcuts for both image lists and individual images", %{conn: conn} do
      response = conn |> get(~p"/documentation/shortcuts") |> html_response(200)

      assert response =~ "<h1>Keyboard Shortcuts</h1>"
      assert response =~ "<h2>Image Lists</h2>"
      assert response =~ "<h2>Image Pages</h2>"
    end

    test "renders the search guide with local examples and section links", %{conn: conn} do
      response = conn |> get(~p"/documentation/search_syntax") |> html_response(200)

      assert response =~ "<h1>Search Syntax</h1>"
      assert response =~ ~s(id="date-range")
      assert response =~ ~s(id="supported-fields")
      assert response =~ ~s(id="boosting")
      assert response =~ ~p"/search?#{[q: "score.gte:100"]}"
      assert response =~ ~p"/search?#{[q: "aspect_ratio:1"]}"
    end

    test "does not expose other documentation components by name", %{conn: conn} do
      conn = get(conn, ~p"/documentation/comment_staff_fields")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end

    test "links to the built-in pages from the site layout", %{conn: conn} do
      response = conn |> get(~p"/documentation/shortcuts") |> html_response(200)

      assert response =~ ~s(href="/documentation/api")
      assert response =~ ~s(href="/documentation/shortcuts")
      assert response =~ ~s(href="/documentation/search_syntax")
    end

    test "serves public documentation to assistants", %{conn: conn} do
      conn = log_in_user(conn, Philomena.UsersFixtures.assistant_user_fixture())
      assert conn |> get(~p"/documentation/shortcuts") |> html_response(200) =~ "Image Lists"
    end

    for login <- [
          :register_and_log_in_user,
          :register_and_log_in_moderator,
          :register_and_log_in_admin,
          :register_and_log_in_banned_user,
          :register_and_log_in_banned_admin,
          :register_and_log_in_totp_user
        ] do
      test "serves public documentation after #{login}", context do
        %{conn: conn} = unquote(login)(context)
        response = conn |> get(~p"/documentation/shortcuts") |> html_response(200)

        assert response =~ "<h1>Keyboard Shortcuts</h1>"
      end
    end
  end
end
