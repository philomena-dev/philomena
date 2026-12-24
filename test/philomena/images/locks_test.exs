defmodule Philomena.Images.LocksTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.TagsFixtures

  alias Philomena.Images
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Tags.Tag

  defp locked_tag_names(image) do
    image
    |> Repo.reload!()
    |> Repo.preload(:locked_tags)
    |> Map.fetch!(:locked_tags)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  describe "update_image_comment_lock/3" do
    test "a moderator locks comments, clearing commenting_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert {:ok, locked} =
               Images.update_image_comment_lock(actor(moderator), to_string(image.id), true)

      assert locked.id == image.id
      refute locked.commenting_allowed
      refute Repo.reload!(image).commenting_allowed
    end

    test "an admin locks comments" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert {:ok, _} = Images.update_image_comment_lock(actor(admin), to_string(image.id), true)
      refute Repo.reload!(image).commenting_allowed
    end

    test "a moderator unlocks comments, setting commenting_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: false)

      assert {:ok, unlocked} =
               Images.update_image_comment_lock(actor(moderator), to_string(image.id), false)

      assert unlocked.id == image.id
      assert unlocked.commenting_allowed
      assert Repo.reload!(image).commenting_allowed
    end

    test "locking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert {:ok, _} =
               Images.update_image_comment_lock(actor(moderator), to_string(image.id), true)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.CommentLock:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Locked comments on image #{image.id}"
    end

    test "unlocking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: false)

      assert {:ok, _} =
               Images.update_image_comment_lock(actor(moderator), to_string(image.id), false)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.CommentLock:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Unlocked comments on image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert {:ok, locked} = Images.update_image_comment_lock(actor(moderator), image.id, true)
      assert locked.id == image.id
    end

    test "a regular user cannot lock comments and the flag stays set" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert Images.update_image_comment_lock(actor(user), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).commenting_allowed
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot lock comments and the flag stays set" do
      image = image_with_unique_tag_fixture(commenting_allowed: true)

      assert Images.update_image_comment_lock(actor(), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).commenting_allowed
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.update_image_comment_lock(actor(moderator), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.update_image_comment_lock(actor(admin), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_comment_lock(actor(moderator), "not-a-number", true) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_comment_lock(actor(moderator), "99999999999999999999", true) ==
               {:error, :not_found}
    end
  end

  describe "update_image_description_lock/3" do
    test "a moderator locks description editing, clearing description_editing_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert {:ok, locked} =
               Images.update_image_description_lock(actor(moderator), to_string(image.id), true)

      assert locked.id == image.id
      refute locked.description_editing_allowed
      refute Repo.reload!(image).description_editing_allowed
    end

    test "an admin locks description editing" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert {:ok, _} =
               Images.update_image_description_lock(actor(admin), to_string(image.id), true)

      refute Repo.reload!(image).description_editing_allowed
    end

    test "a moderator unlocks description editing, setting description_editing_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: false)

      assert {:ok, unlocked} =
               Images.update_image_description_lock(actor(moderator), to_string(image.id), false)

      assert unlocked.id == image.id
      assert unlocked.description_editing_allowed
      assert Repo.reload!(image).description_editing_allowed
    end

    test "locking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert {:ok, _} =
               Images.update_image_description_lock(actor(moderator), to_string(image.id), true)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.DescriptionLock:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Locked description editing on image #{image.id}"
    end

    test "unlocking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: false)

      assert {:ok, _} =
               Images.update_image_description_lock(actor(moderator), to_string(image.id), false)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.DescriptionLock:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Unlocked description editing on image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert {:ok, locked} =
               Images.update_image_description_lock(actor(moderator), image.id, true)

      assert locked.id == image.id
    end

    test "a regular user cannot lock description editing and the flag stays set" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert Images.update_image_description_lock(actor(user), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).description_editing_allowed
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot lock description editing and the flag stays set" do
      image = image_with_unique_tag_fixture(description_editing_allowed: true)

      assert Images.update_image_description_lock(actor(), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).description_editing_allowed
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.update_image_description_lock(actor(moderator), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.update_image_description_lock(actor(admin), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_description_lock(actor(moderator), "not-a-number", true) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_description_lock(actor(moderator), "99999999999999999999", true) ==
               {:error, :not_found}
    end
  end

  describe "update_image_tag_lock/3" do
    test "a moderator locks tags, clearing tag_editing_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert {:ok, locked} =
               Images.update_image_tag_lock(actor(moderator), to_string(image.id), true)

      assert locked.id == image.id
      refute locked.tag_editing_allowed
      refute Repo.reload!(image).tag_editing_allowed
    end

    test "an admin locks tags" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert {:ok, _} = Images.update_image_tag_lock(actor(admin), to_string(image.id), true)
      refute Repo.reload!(image).tag_editing_allowed
    end

    test "a moderator unlocks tags, setting tag_editing_allowed" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: false)

      assert {:ok, unlocked} =
               Images.update_image_tag_lock(actor(moderator), to_string(image.id), false)

      assert unlocked.id == image.id
      assert unlocked.tag_editing_allowed
      assert Repo.reload!(image).tag_editing_allowed
    end

    test "locking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert {:ok, _} = Images.update_image_tag_lock(actor(moderator), to_string(image.id), true)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.TagLock:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Locked tags on image #{image.id}"
    end

    test "unlocking writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: false)

      assert {:ok, _} = Images.update_image_tag_lock(actor(moderator), to_string(image.id), false)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.TagLock:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Unlocked tags on image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert {:ok, locked} = Images.update_image_tag_lock(actor(moderator), image.id, true)
      assert locked.id == image.id
    end

    test "a regular user cannot lock tags and the flag stays set" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert Images.update_image_tag_lock(actor(user), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).tag_editing_allowed
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot lock tags and the flag stays set" do
      image = image_with_unique_tag_fixture(tag_editing_allowed: true)

      assert Images.update_image_tag_lock(actor(), to_string(image.id), true) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).tag_editing_allowed
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.update_image_tag_lock(actor(moderator), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.update_image_tag_lock(actor(admin), "2147483647", true) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_tag_lock(actor(moderator), "not-a-number", true) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_tag_lock(actor(moderator), "99999999999999999999", true) ==
               {:error, :not_found}
    end
  end

  describe "update_image_locked_tags/3" do
    test "a moderator replaces the locked-tags list" do
      moderator = moderator_user_fixture()
      image = image_fixture()
      tag_fixture(name: "old lock")
      tag_fixture(name: "cute")

      # Seed a starting locked tag, then replace it wholesale.
      {:ok, _} =
        Images.update_image_locked_tags(actor(moderator), image.id, %{"tag_input" => "old lock"})

      assert locked_tag_names(image) == ["old lock"]

      assert {:ok, updated} =
               Images.update_image_locked_tags(actor(moderator), to_string(image.id), %{
                 "tag_input" => "safe, cute"
               })

      assert updated.id == image.id
      assert locked_tag_names(image) == ["cute", "safe"]
    end

    test "an empty tag_input clears the locked-tags list" do
      moderator = moderator_user_fixture()
      image = image_fixture()
      tag_fixture(name: "cute")

      {:ok, _} =
        Images.update_image_locked_tags(actor(moderator), image.id, %{"tag_input" => "safe, cute"})

      assert locked_tag_names(image) == ["cute", "safe"]

      assert {:ok, _} =
               Images.update_image_locked_tags(actor(moderator), to_string(image.id), %{
                 "tag_input" => ""
               })

      assert locked_tag_names(image) == []
    end

    test "an admin replaces the locked-tags list" do
      admin = admin_user_fixture()
      image = image_fixture()

      assert {:ok, _} =
               Images.update_image_locked_tags(actor(admin), to_string(image.id), %{
                 "tag_input" => "safe"
               })

      assert locked_tag_names(image) == ["safe"]
    end

    test "only locks existing tags without expanding implications" do
      moderator = moderator_user_fixture()
      image = image_fixture()
      implied = tag_fixture(name: "locked implied")
      selected = tag_fixture(name: "locked selected")

      selected =
        selected
        |> Repo.preload(:implied_tags)
        |> change()
        |> put_assoc(:implied_tags, [implied])
        |> Repo.update!()

      missing = unique_tag_name()

      assert {:ok, _} =
               Images.update_image_locked_tags(actor(moderator), image.id, %{
                 "tag_input" => "#{selected.name}, #{missing}"
               })

      assert locked_tag_names(image) == [selected.name]
      assert Repo.get_by(Tag, name: missing) == nil
    end

    test "a successful update writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_fixture()

      assert {:ok, _} =
               Images.update_image_locked_tags(actor(moderator), to_string(image.id), %{
                 "tag_input" => "safe, cute"
               })

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.TagLock:update"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Updated list of locked tags on image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_fixture()

      assert {:ok, updated} =
               Images.update_image_locked_tags(actor(moderator), image.id, %{
                 "tag_input" => "safe"
               })

      assert updated.id == image.id
      assert locked_tag_names(image) == ["safe"]
    end

    test "a regular user cannot update and the list and log stay untouched" do
      user = confirmed_user_fixture()
      image = image_fixture()

      {:ok, _} =
        Images.update_image_locked_tags(actor(moderator_user_fixture()), image.id, %{
          "tag_input" => "safe"
        })

      Repo.delete_all(ModerationLog)

      assert Images.update_image_locked_tags(actor(user), to_string(image.id), %{
               "tag_input" => "cute"
             }) ==
               {:error, :unauthorized}

      assert locked_tag_names(image) == ["safe"]
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot update and the list and log stay untouched" do
      image = image_fixture()

      {:ok, _} =
        Images.update_image_locked_tags(actor(moderator_user_fixture()), image.id, %{
          "tag_input" => "safe"
        })

      Repo.delete_all(ModerationLog)

      assert Images.update_image_locked_tags(actor(), to_string(image.id), %{
               "tag_input" => "cute"
             }) ==
               {:error, :unauthorized}

      assert locked_tag_names(image) == ["safe"]
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      moderator = moderator_user_fixture()

      assert Images.update_image_locked_tags(actor(moderator), "2147483647", %{
               "tag_input" => "safe"
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      admin = admin_user_fixture()

      assert Images.update_image_locked_tags(actor(admin), "2147483647", %{"tag_input" => "safe"}) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_locked_tags(actor(moderator), "not-a-number", %{
               "tag_input" => "safe"
             }) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_locked_tags(actor(moderator), "99999999999999999999", %{
               "tag_input" => "safe"
             }) ==
               {:error, :not_found}
    end
  end
end
