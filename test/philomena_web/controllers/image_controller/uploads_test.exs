defmodule PhilomenaWeb.ImageController.UploadsTest do
  use PhilomenaWeb.ConnCase, async: false

  # The supervised upload task uses the shared SQL sandbox connection.

  import Philomena.AsyncUpload
  import Philomena.ImagesFixtures

  alias Philomena.Images.Image
  alias Philomena.Repo

  setup do
    allow_async_uploads()
  end

  describe "POST /images" do
    test "creates an image from a logged-in upload", %{conn: conn} do
      %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})

      conn =
        post(conn, ~p"/images", %{
          "image" => %{
            "image" => png_upload(),
            "tag_input" => "safe, solo, pony",
            "description" => "An uploaded image"
          }
        })

      image = Repo.get_by!(Image, description: "An uploaded image")
      assert image.user_id == user.id
      assert redirected_to(conn) == ~p"/images/#{image}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Image created successfully."

      await_async_upload()
    end

    test "creates an image from an anonymous upload", %{conn: conn} do
      conn =
        conn
        |> put_unique_ip()
        |> post(~p"/images", %{
          "image" => %{
            "image" => png_upload(),
            "tag_input" => "safe, solo, pony",
            "description" => "An anonymously uploaded image"
          }
        })

      image = Repo.get_by!(Image, description: "An anonymously uploaded image")
      assert image.user_id == nil
      assert redirected_to(conn) == ~p"/images/#{image}"

      await_async_upload()
    end
  end
end
