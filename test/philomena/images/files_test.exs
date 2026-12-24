defmodule Philomena.Images.FilesTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Images

  describe "update_image_file/3 duplicate detection" do
    # Root cause of the fixed bug: replacing an image's file with a
    # byte-identical copy. The image's own row still holds that file's
    # orig_sha512_hash, so the dedup lookup matches the image against itself;
    # the self-exclusion (other_image.id == changeset.data.id) lets it through
    # instead of raising a spurious "already been uploaded" error. The old code
    # sidestepped this by nulling the hash first; now no nulling is needed.
    test "allows replacing a file with a byte-identical copy of the image's own file" do
      sha = png_upload_sha512()
      image = image_with_unique_tag_fixture(image_sha512_hash: sha, image_orig_sha512_hash: sha)

      moderator = moderator_user_fixture()

      assert {:ok, updated} =
               Images.update_image_file(actor(moderator), image.id, media_png_upload())

      # The dedup fingerprint is still set - it is overwritten with the (same)
      # new file's hash, never nulled.
      assert updated.image_orig_sha512_hash == sha
    end

    # A file matching a *different* image is still rejected - the self-exclusion
    # only spares the image being updated, not genuine cross-image duplicates.
    # update_image_file returns the changeset error tuple unchanged.
    test "rejects replacing a file with one already uploaded as another image" do
      dup_sha = png_upload_sha512()

      other =
        image_with_unique_tag_fixture(image_sha512_hash: dup_sha, image_orig_sha512_hash: dup_sha)

      image = image_with_unique_tag_fixture()

      moderator = moderator_user_fixture()

      assert {:error, changeset} =
               Images.update_image_file(actor(moderator), image.id, media_png_upload())

      assert "has already been uploaded: it's image #{other.id}" in errors_on(changeset).image
      # The target image keeps its own fingerprint.
      assert Repo.reload!(image).image_orig_sha512_hash == image.image_orig_sha512_hash
    end
  end

  describe "delete_image_hash/2" do
    test "a moderator clears the hash and gets the updated image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()
      assert image.image_orig_sha512_hash != nil

      assert {:ok, cleared} = Images.delete_image_hash(actor(moderator), to_string(image.id))
      assert cleared.id == image.id
      assert cleared.image_orig_sha512_hash == nil
      assert Repo.reload!(image).image_orig_sha512_hash == nil
    end

    test "an admin clears the hash" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, cleared} = Images.delete_image_hash(actor(admin), to_string(image.id))
      assert cleared.id == image.id
      assert Repo.reload!(image).image_orig_sha512_hash == nil
    end

    test "a regular user cannot clear the hash and it stays set" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.delete_image_hash(actor(user), to_string(image.id)) == {:error, :unauthorized}
      assert Repo.reload!(image).image_orig_sha512_hash == image.image_orig_sha512_hash
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot clear the hash and it stays set" do
      # A nil actor fails the :hide authorization on the loaded image, so this is
      # a clean unauthorized rather than a crash.
      image = image_with_unique_tag_fixture()

      assert Images.delete_image_hash(actor(), to_string(image.id)) == {:error, :unauthorized}
      assert Repo.reload!(image).image_orig_sha512_hash == image.image_orig_sha512_hash
      assert moderation_log_count() == 0
    end

    test "a successful clear writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.delete_image_hash(actor(moderator), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Hash:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Cleared hash of image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, cleared} = Images.delete_image_hash(actor(moderator), image.id)
      assert cleared.id == image.id
    end

    test "a moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.delete_image_hash(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.delete_image_hash(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.delete_image_hash(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, ahead of any authorization.
      moderator = moderator_user_fixture()

      assert Images.delete_image_hash(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "create_image_repair/2" do
    test "a moderator flags the image for reprocessing and gets the image" do
      # The engine writes with update_all, so the returned struct still carries
      # the pre-repair flags; the cleared flags show on reload.
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(processed: true, thumbnails_generated: true)

      assert {:ok, repaired} = Images.create_image_repair(actor(moderator), to_string(image.id))
      assert repaired.id == image.id

      reloaded = Repo.reload!(image)
      refute reloaded.processed
      refute reloaded.thumbnails_generated
    end

    test "an admin flags the image for reprocessing" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(processed: true, thumbnails_generated: true)

      assert {:ok, repaired} = Images.create_image_repair(actor(admin), to_string(image.id))
      assert repaired.id == image.id

      reloaded = Repo.reload!(image)
      refute reloaded.processed
      refute reloaded.thumbnails_generated
    end

    test "a regular user cannot repair and the flags stay set" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(processed: true, thumbnails_generated: true)

      assert Images.create_image_repair(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(image)
      assert reloaded.processed
      assert reloaded.thumbnails_generated
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot repair and the flags stay set" do
      # A nil actor fails the :hide authorization on the loaded image, so this is
      # a clean unauthorized rather than a crash.
      image = image_with_unique_tag_fixture(processed: true, thumbnails_generated: true)

      assert Images.create_image_repair(actor(), to_string(image.id)) == {:error, :unauthorized}

      reloaded = Repo.reload!(image)
      assert reloaded.processed
      assert reloaded.thumbnails_generated
      assert moderation_log_count() == 0
    end

    test "a successful repair writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.create_image_repair(actor(moderator), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Repair:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Repaired image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, repaired} = Images.create_image_repair(actor(moderator), image.id)
      assert repaired.id == image.id
    end

    test "a moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.create_image_repair(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.create_image_repair(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_repair(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, ahead of any authorization.
      moderator = moderator_user_fixture()

      assert Images.create_image_repair(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "update_image_file/3" do
    test "a moderator replaces the file and gets the image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, updated} =
               Images.update_image_file(actor(moderator), to_string(image.id), media_png_upload())

      assert updated.id == image.id
      assert Repo.reload!(image).image_sha512_hash == png_upload_sha512()
    end

    test "an admin replaces the file" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.update_image_file(actor(admin), to_string(image.id), media_png_upload())

      assert Repo.reload!(image).image_sha512_hash == png_upload_sha512()
    end

    test "a successful replacement writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.update_image_file(actor(moderator), to_string(image.id), media_png_upload())

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.File:update"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Updated file of image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, updated} =
               Images.update_image_file(actor(moderator), image.id, media_png_upload())

      assert updated.id == image.id
    end

    test "a file duplicating another image is a changeset error with no log" do
      moderator = moderator_user_fixture()
      dup_sha = png_upload_sha512()

      _other =
        image_with_unique_tag_fixture(image_sha512_hash: dup_sha, image_orig_sha512_hash: dup_sha)

      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_file(actor(moderator), to_string(image.id), media_png_upload())

      assert moderation_log_count() == 0
    end

    test "a missing file is a changeset error with no log" do
      # With no "image" key the upload analysis fails the required-file check, so
      # the engine returns the changeset error the wrapper passes straight
      # through without logging.
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_file(actor(moderator), to_string(image.id), nil)

      assert moderation_log_count() == 0
    end

    test "a moderator replaces a hidden image" do
      moderator = moderator_user_fixture()

      image =
        image_with_unique_tag_fixture(hidden_from_users: true, hidden_image_key: "hidden-key")

      assert {:ok, updated} =
               Images.update_image_file(actor(moderator), to_string(image.id), media_png_upload())

      assert updated.id == image.id
      assert updated.hidden_from_users
      assert Repo.reload!(image).image_sha512_hash == png_upload_sha512()
      assert moderation_log_count() == 1
    end

    test "a regular user on a hidden image is unauthorized, not deleted" do
      # Authorization runs before the hidden-state check, so a regular user fails
      # :hide and never reaches the deleted branch.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.update_image_file(actor(user), to_string(image.id), media_png_upload()) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a regular user cannot replace the file" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.update_image_file(actor(user), to_string(image.id), media_png_upload()) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot replace the file" do
      image = image_with_unique_tag_fixture()

      assert Images.update_image_file(actor(), to_string(image.id), media_png_upload()) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.update_image_file(actor(moderator), "2147483647", media_png_upload()) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.update_image_file(actor(admin), "2147483647", media_png_upload()) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_file(actor(moderator), "not-a-number", media_png_upload()) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_file(
               actor(moderator),
               "99999999999999999999",
               media_png_upload()
             ) ==
               {:error, :not_found}
    end
  end
end
