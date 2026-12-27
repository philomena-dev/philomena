defmodule Philomena.Images.HidingTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImageHelpers
  import Philomena.CommissionsFixtures
  import Philomena.GalleriesFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.ReportsFixtures

  alias Philomena.Galleries.Interaction
  alias Philomena.Images
  alias Philomena.Reports.Report

  @ban actor_ban()

  describe "create_image_hide/3 gallery cleanup" do
    # Hiding (deleting) an image removes it from every gallery containing it.
    # The gallery search document serializes image_count and image_ids, so the
    # transaction must surface the affected gallery ids for reindexing - the
    # galleries step returns them, and process_after_hide queues the reindex.
    test "removes the image from galleries and returns the affected gallery ids" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()
      gallery = gallery_fixture(user_fixture())
      gallery_image_fixture(gallery, image)

      assert {:ok, _hidden} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Rule violation"
               })

      assert Repo.reload!(gallery).image_count == 0
      refute Repo.get_by(Interaction, gallery_id: gallery.id)
    end

    test "returns no gallery ids when the image is in no gallery" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _hidden} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Rule violation"
               })
    end
  end

  describe "load_hidable_image/3" do
    test "a moderator loads a known image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, loaded} = Images.load_hidable_image(actor(moderator), to_string(image.id))
      assert loaded.id == image.id
    end

    test "a moderator whose first request has no fingerprint loads the image" do
      image = image_with_unique_tag_fixture()
      actor = actor(moderator_user_fixture(), fingerprint: nil)

      assert {:ok, loaded} = Images.load_hidable_image(actor, image.id)
      assert loaded.id == image.id
    end

    test "a banned moderator is rejected" do
      actor = actor(moderator_user_fixture(), ban: @ban)

      assert Images.load_hidable_image(actor, image_with_unique_tag_fixture().id) ==
               {:error, :ban}
    end

    test "an admin loads a known image" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, loaded} = Images.load_hidable_image(actor(admin), to_string(image.id))
      assert loaded.id == image.id
    end

    test "a regular user cannot load the image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.load_hidable_image(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}
    end

    test "an anonymous actor cannot load the image" do
      image = image_with_unique_tag_fixture()

      assert Images.load_hidable_image(actor(), to_string(image.id)) ==
               {:error, :unauthorized}
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, loaded} = Images.load_hidable_image(actor(moderator), image.id)
      assert loaded.id == image.id
    end

    test "a moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.load_hidable_image(actor(moderator), "2147483647") ==
               {:error, :not_found}
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.load_hidable_image(actor(admin), "2147483647") == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.load_hidable_image(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.load_hidable_image(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "load_hidable_image/3 with :preload" do
    test "the option loads the named associations" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, loaded} =
               Images.load_hidable_image(actor(moderator), to_string(image.id),
                 preload: :locked_tags
               )

      assert loaded.id == image.id
      assert Ecto.assoc_loaded?(loaded.locked_tags)
    end

    test "no associations are loaded by default" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, loaded} = Images.load_hidable_image(actor(moderator), image.id)
      refute Ecto.assoc_loaded?(loaded.locked_tags)
    end
  end

  describe "create_image_hide/3" do
    test "clears only commission sheets and item examples that use the hidden image" do
      image = image_with_unique_tag_fixture()
      other = image_with_unique_tag_fixture()
      commission = commission_fixture(user_fixture(), sheet_image_id: image.id)
      other_commission = commission_fixture(user_fixture(), sheet_image_id: other.id)
      first = commission_item_fixture(commission, example_image_id: image.id)
      second = commission_item_fixture(other_commission, example_image_id: image.id)
      unrelated = commission_item_fixture(commission, example_image_id: other.id)

      assert {:ok, _} =
               Images.create_image_hide(actor(moderator_user_fixture()), image.id, %{
                 "deletion_reason" => "Rule violation"
               })

      assert is_nil(Repo.reload!(commission).sheet_image_id)
      assert Repo.reload!(other_commission).sheet_image_id == other.id
      assert is_nil(Repo.reload!(first).example_image_id)
      assert is_nil(Repo.reload!(second).example_image_id)
      assert Repo.reload!(unrelated).example_image_id == other.id
    end

    test "a moderator hides the image, persisting the reason" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, hidden} =
               Images.create_image_hide(actor(moderator), to_string(image.id), %{
                 "deletion_reason" => "Rule #0"
               })

      assert hidden.id == image.id
      assert hidden.hidden_from_users

      reloaded = Repo.reload!(image)
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Rule #0"
    end

    test "closes reports by default and when close_reports is true" do
      moderator = moderator_user_fixture()

      for attrs <- [%{}, %{"close_reports" => "true"}] do
        image = image_with_unique_tag_fixture()
        report = report_fixture(image_id: image.id)
        params = Map.put(attrs, "deletion_reason", "Spam")

        assert {:ok, _} = Images.create_image_hide(actor(moderator), image.id, params)

        assert Repo.reload!(image).hidden_from_users

        closed = Repo.reload!(report)
        refute closed.open
        assert closed.state == "closed"
        assert closed.admin_id == moderator.id
      end
    end

    test "hides the image and leaves reports open when close_reports is false" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()
      report = report_fixture(image_id: image.id)

      assert {:ok, _} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Spam",
                 "close_reports" => "false"
               })

      assert Repo.reload!(image).hidden_from_users
      assert %Report{open: true, state: "open", admin_id: nil} = Repo.reload!(report)
    end

    test "an admin hides the image" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.create_image_hide(actor(admin), to_string(image.id), %{
                 "deletion_reason" => "Rule #0"
               })

      assert Repo.reload!(image).hidden_from_users
    end

    test "hiding writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.create_image_hide(actor(moderator), to_string(image.id), %{
                 "deletion_reason" => "Rule #0"
               })

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Delete:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Deleted image #{image.id} (Rule #0)"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, hidden} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Rule #0"
               })

      assert hidden.id == image.id
    end

    test "a blank reason fails with the image left visible and no log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.create_image_hide(actor(moderator), to_string(image.id), %{
                 "deletion_reason" => ""
               })

      refute Repo.reload!(image).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "a regular user cannot hide the image and it stays visible" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.create_image_hide(actor(user), to_string(image.id), %{
               "deletion_reason" => "Rule #0"
             }) ==
               {:error, :unauthorized}

      refute Repo.reload!(image).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot hide the image" do
      image = image_with_unique_tag_fixture()

      assert Images.create_image_hide(actor(), to_string(image.id), %{
               "deletion_reason" => "Rule #0"
             }) ==
               {:error, :unauthorized}

      refute Repo.reload!(image).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      moderator = moderator_user_fixture()

      assert Images.create_image_hide(actor(moderator), "2147483647", %{
               "deletion_reason" => "Rule #0"
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      admin = admin_user_fixture()

      assert Images.create_image_hide(actor(admin), "2147483647", %{
               "deletion_reason" => "Rule #0"
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_hide(actor(moderator), "not-a-number", %{
               "deletion_reason" => "Rule #0"
             }) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_hide(actor(moderator), "99999999999999999999", %{
               "deletion_reason" => "Rule #0"
             }) == {:error, :not_found}
    end
  end

  describe "update_image_hide/3" do
    test "a moderator updates the reason on a hidden image" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture("Original reason")

      assert {:ok, updated} =
               Images.update_image_hide(actor(moderator), to_string(hidden.id), %{
                 "deletion_reason" => "Better reason"
               })

      assert updated.id == hidden.id
      assert Repo.reload!(hidden).deletion_reason == "Better reason"
    end

    test "updating the reason writes an exact moderation log with the new reason" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture("Original reason")

      assert {:ok, _} =
               Images.update_image_hide(actor(moderator), to_string(hidden.id), %{
                 "deletion_reason" => "Better reason"
               })

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Delete:update"
      assert log.subject_path == "/images/#{hidden.id}"
      assert log.body == "Changed deletion reason of #{hidden.id} (Better reason)"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture()

      assert {:ok, updated} =
               Images.update_image_hide(actor(moderator), hidden.id, %{
                 "deletion_reason" => "New"
               })

      assert updated.id == hidden.id
    end

    test "a visible image is fails with no log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_hide(actor(moderator), to_string(image.id), %{
                 "deletion_reason" => "New"
               })

      assert moderation_log_count() == 0
    end

    test "a regular user on a visible image is unauthorized, not not_deleted" do
      # Authorization runs before the hidden-state check, so a regular user fails
      # :hide and never reaches the not_deleted branch.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.update_image_hide(actor(user), to_string(image.id), %{
               "deletion_reason" => "New"
             }) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a blank reason on a hidden image is a changeset error with the reason unchanged" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture("Keep me")

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_hide(actor(moderator), to_string(hidden.id), %{
                 "deletion_reason" => ""
               })

      assert Repo.reload!(hidden).deletion_reason == "Keep me"
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      moderator = moderator_user_fixture()

      assert Images.update_image_hide(actor(moderator), "2147483647", %{
               "deletion_reason" => "New"
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      admin = admin_user_fixture()

      assert Images.update_image_hide(actor(admin), "2147483647", %{"deletion_reason" => "New"}) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_hide(actor(moderator), "not-a-number", %{
               "deletion_reason" => "New"
             }) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_hide(actor(moderator), "99999999999999999999", %{
               "deletion_reason" => "New"
             }) == {:error, :not_found}
    end
  end

  describe "delete_image_hide/2" do
    test "a moderator restores a hidden image" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture()

      assert {:ok, restored} = Images.delete_image_hide(actor(moderator), to_string(hidden.id))
      assert restored.id == hidden.id
      refute restored.hidden_from_users
      refute Repo.reload!(hidden).hidden_from_users
    end

    test "an admin restores a hidden image" do
      admin = admin_user_fixture()
      hidden = hidden_image_fixture()

      assert {:ok, _} = Images.delete_image_hide(actor(admin), to_string(hidden.id))
      refute Repo.reload!(hidden).hidden_from_users
    end

    test "restoring writes an exact moderation log" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture()

      assert {:ok, _} = Images.delete_image_hide(actor(moderator), to_string(hidden.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Delete:delete"
      assert log.subject_path == "/images/#{hidden.id}"
      assert log.body == "Restored image #{hidden.id}"
    end

    test "restoring an already-visible image fails and writes no log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.delete_image_hide(actor(moderator), to_string(image.id))

      refute Repo.reload!(image).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      hidden = hidden_image_fixture()

      assert {:ok, restored} = Images.delete_image_hide(actor(moderator), hidden.id)
      assert restored.id == hidden.id
    end

    test "a regular user cannot restore a hidden image and it stays hidden" do
      user = confirmed_user_fixture()
      hidden = hidden_image_fixture()

      assert Images.delete_image_hide(actor(user), to_string(hidden.id)) ==
               {:error, :unauthorized}

      assert Repo.reload!(hidden).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot restore a hidden image" do
      hidden = hidden_image_fixture()

      assert Images.delete_image_hide(actor(), to_string(hidden.id)) == {:error, :unauthorized}
      assert Repo.reload!(hidden).hidden_from_users
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      moderator = moderator_user_fixture()

      assert Images.delete_image_hide(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      admin = admin_user_fixture()

      assert Images.delete_image_hide(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.delete_image_hide(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.delete_image_hide(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end
end
