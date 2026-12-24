defmodule PhilomenaWeb.TagChangeControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  describe "GET /tag_changes" do
    test "invalid sort field and direction show both errors inline without results", %{conn: conn} do
      conn = get(conn, ~p"/tag_changes?#{[sf: "unknown", sd: "up"]}")
      response = html_response(conn, 200)

      refute Phoenix.Flash.get(conn.assigns.flash, :error)
      assert response =~ ~s(<span class="help-block">Sf is invalid</span>)
      assert response =~ ~s(<span class="help-block">Sd is invalid</span>)
      refute response =~ "Tcq is invalid"
      assert response =~ ~s(action="/tag_changes")
      assert response =~ ~s(value="created_at.gte:1 week ago")
      refute response =~ "Display only:"
      refute response =~ "tag-changes-form"
    end

    test "invalid queries preserve each listing's form and show inline errors", %{conn: conn} do
      user = confirmed_user_fixture()
      image = image_fixture()
      tag = tag_fixture()
      moderator_conn = log_in_user(conn, moderator_user_fixture())

      for {viewer, path, title} <- [
            {conn, ~p"/tag_changes", "Tag Changes"},
            {conn, ~p"/images/#{image}/tag_changes", "Tag Changes for Image ##{image.id}"},
            {conn, ~p"/tags/#{tag}/tag_changes", "Tag Changes for Tag `#{tag.name}'"},
            {conn, ~p"/profiles/#{user}/tag_changes", "Tag Changes for User `#{user.name}'"},
            {moderator_conn, ~p"/ip_profiles/203.0.113.1/tag_changes",
             "Tag Changes for IP `203.0.113.1'"},
            {moderator_conn, ~p"/fingerprint_profiles/d015c342859dde3/tag_changes",
             "Tag Changes for Fingerprint `d015c342859dde3'"}
          ] do
        conn = get(viewer, path, tcq: "(", sf: "tag_count", sd: "asc")
        response = html_response(conn, 200)

        assert response =~ Phoenix.HTML.safe_to_string(Phoenix.HTML.html_escape(title))
        refute Phoenix.Flash.get(conn.assigns.flash, :error)
        assert response =~ ~s(action="#{path}")
        assert response =~ ~s|value="("|
        assert response =~ ~s(<option selected value="tag_count">)
        assert response =~ ~s(<option selected value="asc">)
        assert response =~ ~s(<span class="help-block">Tcq is invalid)
        assert response =~ "Allowed fields"
        refute response =~ "Display only:"
        refute response =~ "page__pagination"
        refute response =~ "tag-changes-form"
        refute response =~ "Revert selected"
      end
    end

    test "missing and malformed image resources use the not-found response", %{conn: conn} do
      conn = get(conn, ~p"/images/not-an-id/tag_changes")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"

      conn = get(conn, ~p"/images/2147483647/tag_changes")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end
  end

  describe "DELETE /tag_changes/:id" do
    test "an unknown id takes the not-found redirect", %{conn: conn} do
      conn = log_in_user(conn, moderator_user_fixture())

      conn = delete(conn, ~p"/tag_changes/#{123_456_789}")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end

    test "a non-integer id redirects with the not-found flash", %{conn: conn} do
      conn = log_in_user(conn, moderator_user_fixture())

      conn = delete(conn, ~p"/tag_changes/not-an-integer")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end
  end
end
