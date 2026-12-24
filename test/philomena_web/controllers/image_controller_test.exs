defmodule PhilomenaWeb.ImageControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  import Philomena.ImagesFixtures

  alias Philomena.Images.Image
  alias Philomena.Repo

  describe "GET /images/:id" do
    test "does not render mutation controls for a banned viewer", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})
      image = image_fixture(faves_count: 7)

      conn = get(conn, ~p"/images/#{image}")
      response = html_response(conn, 200)

      refute response =~ ~s(id="edit-description")
      refute response =~ ~s(id="edit-source")
      refute response =~ ~s(id="edit-tags")
      refute response =~ "interaction--fave"
      refute response =~ "interaction--upvote"
      refute response =~ "interaction--downvote"
      assert response =~ ~r/class="favorites"[^>]*>\s*7\s*</
      assert response =~ "Unsubscribe"
    end

    test "renders the page without moderation forms for a banned admin", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_admin(%{conn: conn})
      image = image_fixture()

      response = html_response(get(conn, ~p"/images/#{image}"), 200)

      assert response =~ "Manage"
      refute response =~ "Deletion reason"
      refute response =~ ~s(id="uploader-form")
    end

    test "renders the deleted page for an anonymous viewer", %{conn: conn} do
      image = image_fixture(hidden_from_users: true)

      conn = get(conn, ~p"/images/#{image}")

      response = html_response(conn, 200)
      assert response =~ "This image has been deleted"
      refute response =~ "Done by:"
    end

    test "renders the deleted page for a regular viewer", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      image = image_fixture(hidden_from_users: true)

      conn = get(conn, ~p"/images/#{image}")

      response = html_response(conn, 200)
      assert response =~ "This image has been deleted"
      refute response =~ "Done by:"
    end

    test "regular viewers do not receive hidden image media or moderation tools", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      image = image_fixture(hidden_from_users: true)

      response = html_response(get(conn, ~p"/images/#{image}"), 200)

      refute response =~ "Done by:"
      refute response =~ ~s(id="image_options_area")
      refute response =~ "data-uris="
    end

    test "redirects a merged duplicate to its target", %{conn: conn} do
      target = image_fixture()
      duplicate = image_fixture(hidden_from_users: true, duplicate_id: target.id)

      conn = get(conn, ~p"/images/#{duplicate}")

      assert redirected_to(conn) == ~p"/images/#{target}"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "has been marked a duplicate of the image below"
    end

    test "redirects to / for an unknown id", %{conn: conn} do
      conn = get(conn, ~p"/images/999999999")

      assert redirected_to(conn) == "/"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "Couldn't find what you were looking for!"
    end

    # NOTE: load_image now parses the id first, so a non-integer id redirects
    # with the not-found flash rather than raising a cast error.
    test "redirects to / with the not-found flash for a non-integer id", %{conn: conn} do
      conn = get(conn, ~p"/images/not-a-number")

      assert redirected_to(conn) == "/"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "Couldn't find what you were looking for!"
    end
  end

  describe "GET /images/new" do
    test "redirects banned users back", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})

      conn = get(conn, ~p"/images/new")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "You are currently banned."
    end
  end

  describe "POST /images" do
    test "redirects banned users back", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})

      conn =
        post(conn, ~p"/images", %{
          "image" => %{"image" => png_upload(), "tag_input" => "safe, solo, pony"}
        })

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "You are currently banned."
      assert Repo.aggregate(Image, :count) == 0
    end
  end
end
