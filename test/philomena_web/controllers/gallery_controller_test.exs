defmodule PhilomenaWeb.GalleryControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  import Ecto.Query
  import Philomena.GalleriesFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Galleries.Gallery

  describe "GET /galleries/:id" do
    test "redirects to / for an unknown id", %{conn: conn} do
      conn = get(conn, ~p"/galleries/999999999")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end
  end

  describe "GET /galleries/new" do
    test "redirects anonymous users to the login page", %{conn: conn} do
      conn = get(conn, ~p"/galleries/new")

      assert redirected_to(conn) == ~p"/sessions/new"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "You must log in to access this page."
    end

    test "renders the form for logged-in users", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      response = html_response(get(conn, ~p"/galleries/new"), 200)

      assert response =~ "New Gallery - Derpibooru"
      assert response =~ "Create a Gallery"
    end

    test "redirects banned users with the ban flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})

      conn = get(conn, ~p"/galleries/new")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "You are currently banned"
    end

    test "renders the form without a fingerprint", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      conn = get(without_fingerprint(conn), ~p"/galleries/new")

      assert html_response(conn, 200) =~ "New Gallery - Derpibooru"
    end
  end

  describe "POST /galleries" do
    test "creates the gallery and redirects to it", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      thumbnail = image_fixture()

      conn =
        post(conn, ~p"/galleries", %{
          "gallery" => %{
            "title" => "A new test gallery",
            "thumbnail_id" => to_string(thumbnail.id),
            "spoiler_warning" => "",
            "description" => "Test gallery description"
          }
        })

      gallery = Philomena.Repo.one!(from g in Gallery, where: g.user_id == ^user.id)

      assert redirected_to(conn) == ~p"/galleries/#{gallery}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Gallery successfully created."
      assert gallery.title == "A new test gallery"
      assert gallery.thumbnail_id == thumbnail.id
    end

    test "re-renders the form when the title is blank", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      thumbnail = image_fixture()

      conn =
        post(conn, ~p"/galleries", %{
          "gallery" => %{"title" => "", "thumbnail_id" => to_string(thumbnail.id)}
        })

      response = html_response(conn, 200)
      assert response =~ "Create a Gallery"
      refute Philomena.Repo.exists?(from g in Gallery, where: g.user_id == ^user.id)
    end

    test "redirects banned users with the ban flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})

      conn = post(conn, ~p"/galleries", %{})

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "You are currently banned"
    end

    test "without a fingerprint redirects to / with the authorization flash", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})

      conn =
        post(without_fingerprint(conn), ~p"/galleries", %{
          "gallery" => %{
            "title" => "A new test gallery",
            "thumbnail_id" => to_string(image_fixture().id)
          }
        })

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
      refute Philomena.Repo.exists?(from g in Gallery, where: g.user_id == ^user.id)
    end
  end

  describe "GET /galleries/:id/edit" do
    test "redirects anonymous users to the login page", %{conn: conn} do
      gallery = gallery_fixture(confirmed_user_fixture())

      conn = get(conn, ~p"/galleries/#{gallery}/edit")

      assert redirected_to(conn) == ~p"/sessions/new"
    end

    test "renders the form for the gallery's owner", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      response = html_response(get(conn, ~p"/galleries/#{gallery}/edit"), 200)

      assert response =~ "Editing Gallery - Derpibooru"
    end

    test "redirects other users with the authorization flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(confirmed_user_fixture())

      conn = get(conn, ~p"/galleries/#{gallery}/edit")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
    end

    test "renders the form for a moderator", %{conn: conn} do
      %{conn: conn} = register_and_log_in_moderator(%{conn: conn})
      gallery = gallery_fixture(confirmed_user_fixture())

      response = html_response(get(conn, ~p"/galleries/#{gallery}/edit"), 200)

      assert response =~ "Editing Gallery - Derpibooru"
    end

    test "redirects to / with the not-found flash for an unknown id", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      conn = get(conn, ~p"/galleries/999999999/edit")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Couldn't find"
    end

    test "renders the form for the owner without a fingerprint", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      conn = get(without_fingerprint(conn), ~p"/galleries/#{gallery}/edit")

      assert html_response(conn, 200) =~ "Editing Gallery - Derpibooru"
    end
  end

  describe "PATCH /galleries/:id" do
    test "updates the gallery as its owner", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      conn =
        patch(conn, ~p"/galleries/#{gallery}", %{
          "gallery" => %{"title" => "Renamed test gallery"}
        })

      assert redirected_to(conn) == ~p"/galleries/#{gallery}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Gallery successfully updated."
      assert Philomena.Repo.reload!(gallery).title == "Renamed test gallery"
    end

    test "PUT also updates the gallery", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      conn =
        put(conn, ~p"/galleries/#{gallery}", %{"gallery" => %{"title" => "Renamed via PUT"}})

      assert redirected_to(conn) == ~p"/galleries/#{gallery}"
      assert Philomena.Repo.reload!(gallery).title == "Renamed via PUT"
    end

    test "re-renders the form when the title is blank", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      conn = patch(conn, ~p"/galleries/#{gallery}", %{"gallery" => %{"title" => ""}})

      assert html_response(conn, 200) =~ "Editing Gallery"
      assert Philomena.Repo.reload!(gallery).title == gallery.title
    end

    test "redirects other users with the authorization flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(confirmed_user_fixture())

      conn = patch(conn, ~p"/galleries/#{gallery}", %{"gallery" => %{"title" => "Hijacked"}})

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
      assert Philomena.Repo.reload!(gallery).title == gallery.title
    end

    test "without a fingerprint redirects to / with the authorization flash", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(user)

      conn =
        patch(without_fingerprint(conn), ~p"/galleries/#{gallery}", %{
          "gallery" => %{"title" => "Renamed test gallery"}
        })

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
      assert Philomena.Repo.reload!(gallery).title == gallery.title
    end
  end

  describe "DELETE /galleries/:id" do
    test "redirects other users with the authorization flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      gallery = gallery_fixture(confirmed_user_fixture())

      conn = delete(conn, ~p"/galleries/#{gallery}")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You can't access that page."
      refute Philomena.Repo.reload(gallery) == nil
    end

    test "redirects banned users with the ban flash", %{conn: conn} do
      %{conn: conn} = register_and_log_in_banned_user(%{conn: conn})

      conn = delete(conn, ~p"/galleries/999999999")

      assert redirected_to(conn) == "/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "You are currently banned"
    end
  end
end
