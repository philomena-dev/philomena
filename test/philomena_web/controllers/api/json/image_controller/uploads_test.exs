defmodule PhilomenaWeb.Api.Json.ImageController.UploadsTest do
  use PhilomenaWeb.ConnCase, async: false

  # The supervised upload task uses the shared SQL sandbox connection.

  import Philomena.AsyncUpload
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images.Image
  alias Philomena.Repo

  @png_fixture Path.absname("test/support/fixtures/files/upload-test.png")

  setup do
    allow_async_uploads()
  end

  describe "POST /api/v1/json/images" do
    test "creates an image from a direct upload", %{conn: conn} do
      user = confirmed_user_fixture()

      conn =
        conn
        |> put_req_header("user-agent", "Test/1.0")
        |> post(~p"/api/v1/json/images?key=#{user.authentication_token}", %{
          "image" => %{
            "image" => png_upload(),
            "tag_input" => "safe, solo, pony",
            "description" => "An uploaded image"
          }
        })

      assert %{"image" => image, "interactions" => []} = json_response(conn, 200)

      assert %{
               "width" => 1,
               "height" => 1,
               "mime_type" => "image/png",
               "format" => "png",
               "description" => "An uploaded image",
               "processed" => false,
               "thumbnails_generated" => false,
               "uploader" => uploader,
               "uploader_id" => uploader_id
             } = image

      assert uploader == user.name
      assert uploader_id == user.id
      assert Enum.sort(image["tags"]) == ["pony", "safe", "solo"]

      assert %Image{} = Repo.get(Image, image["id"])

      await_async_upload()
    end

    test "creates an image by scraping the url parameter", %{conn: conn} do
      user = confirmed_user_fixture()
      png = File.read!(@png_fixture)

      Req.Test.stub(PhilomenaProxy.Http, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("image/png")
        |> Plug.Conn.resp(200, png)
      end)

      url = "https://example.com/art/upload-test.png"

      conn =
        conn
        |> put_req_header("user-agent", "Test/1.0")
        |> post(~p"/api/v1/json/images?key=#{user.authentication_token}&url=#{url}", %{
          "image" => %{"tag_input" => "safe, solo, pony"}
        })

      assert %{"image" => %{"width" => 1, "height" => 1, "mime_type" => "image/png"}} =
               json_response(conn, 200)

      await_async_upload()
    end
  end
end
