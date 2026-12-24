defmodule Philomena.Images.UploadsTest do
  use Philomena.DataCase, async: true

  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Images
  alias Philomena.Images.Image

  @ban actor_ban()

  describe "create_image/2 duplicate detection" do
    # image_changeset's prepare_changes rejects a new upload whose
    # image_orig_sha512_hash already belongs to another image. On INSERT the
    # changeset's data.id is nil, so the self-exclusion added to fix the file
    # replacement bug never applies here - a genuine duplicate is still a
    # duplicate. create_image surfaces the changeset error as the raw Multi
    # failure tuple {:error, :image, changeset, changes}.
    test "rejects a new upload whose file duplicates an existing image's hash" do
      existing = image_fixture(image_orig_sha512_hash: png_upload_sha512())
      user = user_fixture()

      attrs = %{"tag_input" => "safe, solo, mare"}
      upload = media_png_upload()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Images.create_image(actor(user), attrs, upload)

      assert "has already been uploaded: it's image #{existing.id}" in errors_on(changeset).image
    end
  end

  describe "new_image/1" do
    test "a normal actor gets the upload form changeset" do
      assert {:ok, %Ecto.Changeset{}} = Images.new_image(actor(confirmed_user_fixture()))
    end

    test "an anonymous actor gets the upload form changeset" do
      assert {:ok, %Ecto.Changeset{}} = Images.new_image(actor())
    end

    test "a banned actor may not reach the form" do
      assert Images.new_image(actor(confirmed_user_fixture(), ban: @ban)) == {:error, :ban}
    end

    test "a banned actor is rejected even with a fingerprint" do
      actor = actor(confirmed_user_fixture(), ban: @ban, fingerprint: "d015c342859dde3")

      assert Images.new_image(actor) == {:error, :ban}
    end

    test "an actor whose first request has no fingerprint gets the form changeset" do
      assert {:ok, %Ecto.Changeset{}} = Images.new_image(actor(nil, fingerprint: nil))
    end
  end

  describe "create_image/3" do
    test "invalid upload source URLs return an image-backed changeset" do
      actor = actor(confirmed_user_fixture())

      assert {:error, %Ecto.Changeset{data: %Image{} = image} = changeset} =
               Images.create_image(
                 actor,
                 %{
                   "tag_input" => "safe, solo, pony",
                   "sources" => %{"0" => %{"source" => "not-a-url"}}
                 },
                 media_png_upload()
               )

      assert image.id == nil
      assert [%Ecto.Changeset{} = source_changeset] = get_change(changeset, :sources)
      assert "has invalid format" in errors_on(source_changeset).source
    end

    test "a banned actor may not upload" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.create_image(actor, %{"tag_input" => "safe"}, media_png_upload()) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint may not upload" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.create_image(actor, %{"tag_input" => "safe"}, media_png_upload()) ==
               {:error, :unauthorized}
    end

    test "a ban outranks a missing fingerprint" do
      actor = actor(confirmed_user_fixture(), ban: @ban, fingerprint: nil)

      assert Images.create_image(actor, %{"tag_input" => "safe"}, media_png_upload()) ==
               {:error, :ban}
    end

    test "an over-limit actor is rate limited and no image is created" do
      # The :image_create counter is primed past the limit, so the rate check
      # (after write-access, before create_image) refuses the upload, spawning no
      # background process.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :image_create)

      assert Images.create_image(actor, %{"tag_input" => "safe"}, media_png_upload()) ==
               {:error, :rate_limited}

      assert Repo.aggregate(Image, :count) == 0
    end

    test "the rate check precedes create_image: over-limit with empty params is still rate limited" do
      # create_image would reject empty params, but the rate check runs first, so
      # an over-limit actor gets :rate_limited rather than a create failure.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :image_create)

      assert Images.create_image(actor, %{}, nil) == {:error, :rate_limited}
    end
  end
end
