defmodule Philomena.Images.SuccessfulUploadsTest do
  use Philomena.DataCase, async: false

  # The supervised upload task uses the shared SQL sandbox connection.

  import Philomena.ImageHelpers
  import Philomena.AsyncUpload
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.RulesFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.Reports.Report
  alias Philomena.Images.Image

  describe "create_image/3" do
    setup do
      allow_async_uploads()
    end

    test "a normal actor uploads an image and the row exists" do
      actor = actor(confirmed_user_fixture())
      :ok = Events.subscribe_events()

      assert {:ok, %Image{} = image} =
               Images.create_image(
                 actor,
                 %{"tag_input" => "safe, solo, pony"},
                 media_png_upload()
               )

      assert Repo.get(Image, image.id)
      assert source_urls(image) == []

      image_id = image.id
      refute_receive %Events.ImageCreate{image: %Image{id: ^image_id}}
      await_async_upload()
    end

    test "broadcasts create event when a verified actor uploads an image" do
      actor = actor(verified_user_fixture())
      :ok = Events.subscribe_events()

      assert {:ok, %Image{} = image} =
               Images.create_image(
                 actor,
                 %{"tag_input" => "safe, solo, pony"},
                 media_png_upload()
               )

      image_id = image.id
      assert_receive %Events.ImageCreate{image: %Image{id: ^image_id}}
      await_async_upload()
    end

    test "uploads valid nested source params and persists the source rows" do
      actor = actor(confirmed_user_fixture())
      sources = ["https://example.com/first", "https://example.com/second"]

      assert {:ok, image} =
               Images.create_image(
                 actor,
                 %{
                   "tag_input" => "safe, solo, pony",
                   "sources" =>
                     sources
                     |> Enum.with_index()
                     |> Map.new(fn {source, index} ->
                       {to_string(index), %{"source" => source}}
                     end)
                 },
                 media_png_upload()
               )

      assert source_urls(image) == Enum.sort(sources)
      await_async_upload()
    end

    test "ignores blank source rows during upload" do
      actor = actor(confirmed_user_fixture())

      assert {:ok, image} =
               Images.create_image(
                 actor,
                 %{
                   "tag_input" => "safe, solo, pony",
                   "sources" => %{
                     "0" => %{"source" => ""},
                     "1" => %{"source" => "https://example.com/source"},
                     "2" => %{"source" => ""}
                   }
                 },
                 media_png_upload()
               )

      assert source_urls(image) == ["https://example.com/source"]
      await_async_upload()
    end

    test "a trusted actor's approved upload increments the count and suggests verification" do
      user = admin_user_fixture()
      rule_fixture(name: "Verification")

      user
      |> Ecto.Changeset.change(images_count: 4)
      |> Repo.update!()

      assert {:ok, image} =
               Images.create_image(
                 actor(user),
                 %{"tag_input" => "safe, solo, pony"},
                 media_png_upload()
               )

      assert image.approved
      assert Repo.reload!(user).images_count == 5

      assert %Report{reported_user_id: user_id, system: true} =
               Repo.one!(from report in Report, where: report.reported_user_id == ^user.id)

      assert user_id == user.id

      await_async_upload()
    end

    test "a successful upload records the counter" do
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :image_create)

      assert {:ok, %Image{}} =
               Images.create_image(
                 actor,
                 %{"tag_input" => "safe, solo, pony"},
                 media_png_upload()
               )

      # Recording happens synchronously once create_image succeeds.
      assert rate_limit_count(actor, :image_create) == "1"

      await_async_upload()
    end
  end
end
