defmodule Philomena.Images.MetadataTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.Images.Image

  @ban actor_ban()

  describe "update_image_anonymous/3" do
    test "a moderator sets anonymity, flagging the image anonymous" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: false)

      assert {:ok, updated} = Images.update_anonymous(actor(moderator), to_string(image.id), true)
      assert updated.id == image.id
      assert updated.anonymous
      assert Repo.reload!(image).anonymous
    end

    test "an admin sets anonymity" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: false)

      assert {:ok, _} = Images.update_anonymous(actor(admin), to_string(image.id), true)
      assert Repo.reload!(image).anonymous
    end

    test "a moderator clears anonymity" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: true)

      assert {:ok, updated} =
               Images.update_anonymous(actor(moderator), to_string(image.id), false)

      assert updated.id == image.id
      refute updated.anonymous
      refute Repo.reload!(image).anonymous
    end

    test "setting anonymity writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: false)

      assert {:ok, _} = Images.update_anonymous(actor(moderator), to_string(image.id), true)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Anonymous:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Updated anonymity of image #{image.id}"
    end

    test "clearing anonymity writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: true)

      assert {:ok, _} = Images.update_anonymous(actor(moderator), to_string(image.id), false)

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Anonymous:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Updated anonymity of image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: false)

      assert {:ok, updated} = Images.update_anonymous(actor(moderator), image.id, true)
      assert updated.id == image.id
      assert Repo.reload!(image).anonymous
    end

    test "a regular user is unauthorized on a real image and the flag stays put" do
      # Authorization on :identity_metadata runs before the load, so a regular user is
      # denied without the image ever being touched.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(anonymous: false)

      assert Images.update_anonymous(actor(user), to_string(image.id), true) ==
               {:error, :unauthorized}

      refute Repo.reload!(image).anonymous
      assert moderation_log_count() == 0
    end

    test "a regular user with a garbage id is still unauthorized, not not_found" do
      # The :identity_metadata authorization precedes the id parse, so a non-castable id
      # never reaches the not-found path for an unprivileged actor.
      user = confirmed_user_fixture()

      assert Images.update_anonymous(actor(user), "not-a-number", true) == {:error, :unauthorized}
      assert moderation_log_count() == 0
    end

    test "an anonymous actor is unauthorized on a real image" do
      image = image_with_unique_tag_fixture(anonymous: false)

      assert Images.update_anonymous(actor(), to_string(image.id), true) ==
               {:error, :unauthorized}

      refute Repo.reload!(image).anonymous
      assert moderation_log_count() == 0
    end

    test "an anonymous actor with a garbage id is still unauthorized" do
      assert Images.update_anonymous(actor(), "not-a-number", true) == {:error, :unauthorized}
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      # missing image is a plain not-found rather than unauthorized.
      moderator = moderator_user_fixture()

      assert Images.update_anonymous(actor(moderator), "2147483647", true) == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a moderator with a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_anonymous(actor(moderator), "not-a-number", true) ==
               {:error, :not_found}
    end

    test "a moderator with an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_anonymous(actor(moderator), "99999999999999999999", true) ==
               {:error, :not_found}
    end
  end

  describe "update_image_description/3" do
    test "broadcasts the description and rendered approved image after persistence" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id, description: "Old")
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, {_image, "Old"}} =
               Images.update_image_description(actor(uploader), image.id, %{
                 "description" => "New"
               })

      assert_receive %Events.ImageDescriptionUpdate{
        image_id: ^image_id,
        new_description: "New",
        old_description: "Old"
      }

      assert_receive %Events.ImageUpdate{image: %Image{id: ^image_id}}
    end

    test "does not broadcast for an unapproved image" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id, approved: false)
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, {_image, _old}} =
               Images.update_image_description(actor(uploader), image.id, %{
                 "description" => "New description"
               })

      refute_receive %Events.ImageDescriptionUpdate{image_id: ^image_id}
      refute_receive %Events.ImageUpdate{image: %Image{id: ^image_id}}
    end

    test "the uploader edits its own image, persisting the new description" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id)

      assert {:ok, {updated, old_description}} =
               Images.update_image_description(actor(uploader), to_string(image.id), %{
                 "description" => "A fresh description"
               })

      assert updated.id == image.id
      assert updated.description == "A fresh description"
      assert Repo.reload!(image).description == "A fresh description"
      # NOTE: a never-described image carries the column default "", so the
      # returned prior value is the empty string, not nil.
      assert old_description == ""
      assert moderation_log_count() == 0
    end

    test "old_description carries the exact pre-update value" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id, description: "Original text")

      assert {:ok, {_updated, old_description}} =
               Images.update_image_description(actor(uploader), to_string(image.id), %{
                 "description" => "Replacement text"
               })

      assert old_description == "Original text"
      assert Repo.reload!(image).description == "Replacement text"
    end

    test "a moderator edits another user's image" do
      moderator = moderator_user_fixture()
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id)

      assert {:ok, {updated, _old}} =
               Images.update_image_description(actor(moderator), to_string(image.id), %{
                 "description" => "Moderator edit"
               })

      assert updated.description == "Moderator edit"
      assert Repo.reload!(image).description == "Moderator edit"
    end

    test "accepts an integer id" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id)

      assert {:ok, {updated, _old}} =
               Images.update_image_description(actor(uploader), image.id, %{
                 "description" => "Via int"
               })

      assert updated.description == "Via int"
    end

    test "a banned actor is rejected before any loading, even with a garbage id" do
      # verify_write_access runs first, so a banned actor is {:error, :ban} even
      # against an id that could never parse.
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.update_image_description(actor, "not-a-number", %{"description" => "x"}) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.update_image_description(actor, "not-a-number", %{"description" => "x"}) ==
               {:error, :unauthorized}
    end

    test "the uploader cannot edit when description editing is locked" do
      uploader = confirmed_user_fixture()

      image =
        image_with_unique_tag_fixture(user_id: uploader.id, description_editing_allowed: false)

      assert Images.update_image_description(actor(uploader), to_string(image.id), %{
               "description" => "blocked"
             }) == {:error, :unauthorized}

      assert Repo.reload!(image).description == image.description
    end

    test "a non-uploader regular user cannot edit the image" do
      owner = confirmed_user_fixture()
      other = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert Images.update_image_description(actor(other), to_string(image.id), %{
               "description" => "not mine"
             }) == {:error, :unauthorized}

      assert Repo.reload!(image).description == image.description
    end

    test "an anonymous actor with a fingerprint cannot edit the image" do
      # verify_write_access passes (fingerprint present, no ban) but the nil user
      # fails :edit_description, so this is unauthorized rather than a write.
      owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert Images.update_image_description(actor(), to_string(image.id), %{
               "description" => "anon"
             }) == {:error, :unauthorized}

      assert Repo.reload!(image).description == image.description
    end

    test "an over-long description is a changeset error with the image unchanged" do
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: uploader.id, description: "Original")
      too_long = String.duplicate("a", 50_001)

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_description(actor(uploader), to_string(image.id), %{
                 "description" => too_long
               })

      assert Repo.reload!(image).description == "Original"
    end

    test "an unknown well-formed id is not found for a non-admin actor" do
      # The image loads as nil and a regular user fails :edit_description on the
      # Missing image locators resolve to not-found before authorization.
      assert Images.update_image_description(actor(confirmed_user_fixture()), "2147483647", %{
               "description" => "x"
             }) == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      # found.
      assert Images.update_image_description(actor(admin_user_fixture()), "2147483647", %{
               "description" => "x"
             }) == {:error, :not_found}
    end

    test "a non-castable id is not found for a valid actor" do
      assert Images.update_image_description(actor(confirmed_user_fixture()), "not-a-number", %{
               "description" => "x"
             }) == {:error, :not_found}
    end

    test "an out-of-range id is not found for a valid actor" do
      assert Images.update_image_description(
               actor(confirmed_user_fixture()),
               "99999999999999999999",
               %{
                 "description" => "x"
               }
             ) == {:error, :not_found}
    end
  end

  describe "update_image_uploader/3" do
    test "a moderator reassigns the uploader, preloading the new user with awards" do
      moderator = moderator_user_fixture()
      owner = confirmed_user_fixture()
      new_owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert {:ok, updated} =
               Images.update_image_uploader(actor(moderator), to_string(image.id), %{
                 "username" => new_owner.name
               })

      assert updated.id == image.id
      assert Repo.reload!(image).user_id == new_owner.id

      assert Ecto.assoc_loaded?(updated.user)
      assert updated.user.id == new_owner.id
      assert Ecto.assoc_loaded?(updated.user.awards)
    end

    test "an admin reassigns the uploader" do
      admin = admin_user_fixture()
      owner = confirmed_user_fixture()
      new_owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert {:ok, _} =
               Images.update_image_uploader(actor(admin), to_string(image.id), %{
                 "username" => new_owner.name
               })

      assert Repo.reload!(image).user_id == new_owner.id
    end

    test "an empty username clears the uploader to nil" do
      moderator = moderator_user_fixture()
      owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert {:ok, updated} =
               Images.update_image_uploader(actor(moderator), to_string(image.id), %{
                 "username" => ""
               })

      assert updated.id == image.id
      assert Repo.reload!(image).user_id == nil
    end

    test "reassigning writes an exact moderation log" do
      moderator = moderator_user_fixture()
      new_owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.update_image_uploader(actor(moderator), to_string(image.id), %{
                 "username" => new_owner.name
               })

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Uploader:update"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Changed uploader of image #{image.id}"
    end

    test "clearing the uploader also succeeds and writes the same log" do
      moderator = moderator_user_fixture()
      owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert {:ok, _} =
               Images.update_image_uploader(actor(moderator), to_string(image.id), %{
                 "username" => ""
               })

      log = only_moderation_log!()
      assert log.type == "Image.Uploader:update"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Changed uploader of image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      new_owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, updated} =
               Images.update_image_uploader(actor(moderator), image.id, %{
                 "username" => new_owner.name
               })

      assert updated.id == image.id
      assert Repo.reload!(image).user_id == new_owner.id
    end

    test "an unknown username is a changeset error with the image untouched and no log" do
      moderator = moderator_user_fixture()
      owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(user_id: owner.id)

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_uploader(actor(moderator), to_string(image.id), %{
                 "username" => "no-such-user"
               })

      assert Repo.reload!(image).user_id == owner.id
      assert moderation_log_count() == 0
    end

    test "a regular user is unauthorized on a real image and params" do
      # Authorization on :identity_metadata runs before the load, so a regular user is
      # denied without the image ever being touched.
      user = confirmed_user_fixture()
      new_owner = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.update_image_uploader(actor(user), to_string(image.id), %{
               "username" => new_owner.name
             }) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a regular user with a garbage id and nil params is still unauthorized" do
      # The :identity_metadata authorization precedes the id parse and the params check,
      # so neither the not-found nor the invalid_params path is reached.
      user = confirmed_user_fixture()

      assert Images.update_image_uploader(actor(user), "not-a-number", nil) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "an anonymous actor with a garbage id and nil params is unauthorized" do
      assert Images.update_image_uploader(actor(), "not-a-number", nil) == {:error, :unauthorized}
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed image_id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      # missing image is a plain not-found rather than unauthorized.
      moderator = moderator_user_fixture()
      new_owner = confirmed_user_fixture()

      assert Images.update_image_uploader(actor(moderator), "2147483647", %{
               "username" => new_owner.name
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a moderator with a non-castable image_id is not found" do
      moderator = moderator_user_fixture()
      new_owner = confirmed_user_fixture()

      assert Images.update_image_uploader(actor(moderator), "not-a-number", %{
               "username" => new_owner.name
             }) ==
               {:error, :not_found}
    end

    test "a moderator with an out-of-range image_id is not found" do
      moderator = moderator_user_fixture()
      new_owner = confirmed_user_fixture()

      assert Images.update_image_uploader(actor(moderator), "99999999999999999999", %{
               "username" => new_owner.name
             }) == {:error, :not_found}
    end
  end
end
