defmodule Philomena.Images.ModerationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.RulesFixtures

  alias Philomena.Events
  alias Philomena.ImageFeatures.ImageFeature
  alias Philomena.Images
  alias Philomena.Reports.Report
  alias Philomena.Images.Image

  @approval_pagination %{page_number: 1, page_size: 25}

  defp feature_row_count(image) do
    Repo.aggregate(from(f in ImageFeature, where: f.image_id == ^image.id), :count)
  end

  describe "update_image_scratchpad/3" do
    test "a moderator stores the scratchpad and gets the image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, updated} =
               Images.update_image_scratchpad(actor(moderator), to_string(image.id), %{
                 "scratchpad" => "watch closely"
               })

      assert updated.id == image.id
      assert updated.scratchpad == "watch closely"
      assert Repo.reload!(image).scratchpad == "watch closely"
    end

    test "an admin stores the scratchpad" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _updated} =
               Images.update_image_scratchpad(actor(admin), to_string(image.id), %{
                 "scratchpad" => "noted"
               })

      assert Repo.reload!(image).scratchpad == "noted"
    end

    test "a blank scratchpad clears the field to nil" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(scratchpad: "existing note")

      assert {:ok, updated} =
               Images.update_image_scratchpad(actor(moderator), to_string(image.id), %{
                 "scratchpad" => ""
               })

      assert updated.scratchpad == nil
      assert Repo.reload!(image).scratchpad == nil
    end

    test "a successful update writes an exact moderation log with the new value" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.update_image_scratchpad(actor(moderator), to_string(image.id), %{
                 "scratchpad" => "watch closely"
               })

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Scratchpad:update"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Updated mod notes on image #{image.id} (watch closely)"
    end

    test "clearing the scratchpad logs an empty value in the parentheses" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(scratchpad: "existing note")

      assert {:ok, _} =
               Images.update_image_scratchpad(actor(moderator), to_string(image.id), %{
                 "scratchpad" => ""
               })

      log = only_moderation_log!()
      assert log.body == "Updated mod notes on image #{image.id} ()"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, updated} =
               Images.update_image_scratchpad(actor(moderator), image.id, %{
                 "scratchpad" => "noted"
               })

      assert updated.scratchpad == "noted"
    end

    test "a regular user cannot update and the scratchpad and log stay untouched" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(scratchpad: "existing note")

      assert Images.update_image_scratchpad(actor(user), to_string(image.id), %{
               "scratchpad" => "new"
             }) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).scratchpad == "existing note"
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot update and the scratchpad and log stay untouched" do
      image = image_with_unique_tag_fixture(scratchpad: "existing note")

      assert Images.update_image_scratchpad(actor(), to_string(image.id), %{"scratchpad" => "new"}) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).scratchpad == "existing note"
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      moderator = moderator_user_fixture()

      assert Images.update_image_scratchpad(actor(moderator), "2147483647", %{
               "scratchpad" => "new"
             }) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      admin = admin_user_fixture()

      assert Images.update_image_scratchpad(actor(admin), "2147483647", %{"scratchpad" => "new"}) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_scratchpad(actor(moderator), "not-a-number", %{
               "scratchpad" => "new"
             }) ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.update_image_scratchpad(actor(moderator), "99999999999999999999", %{
               "scratchpad" => "new"
             }) ==
               {:error, :not_found}
    end
  end

  describe "create_image_approve/2" do
    test "broadcasts the image creation" do
      uploader = confirmed_user_fixture()

      image =
        image_with_unique_tag_fixture(
          approved: false,
          user_id: uploader.id,
          sources: ["https://example.test"]
        )

      :ok = Events.subscribe_events()

      assert {:ok, _} = Images.create_image_approve(actor(moderator_user_fixture()), image.id)

      image_id = image.id
      assert_receive %Events.ImageCreate{image: %Image{id: ^image_id}}
    end

    test "queues the image's comments for reindexing with the approved image" do
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, _} = Images.create_image_approve(actor(moderator_user_fixture()), image.id)

      assert_enqueued(
        worker: Philomena.Workers.IndexJob,
        args: %{module: "Comments", column: "image_id", condition: [image.id]}
      )
    end

    test "a moderator approves an unapproved image and gets the image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, approved} = Images.create_image_approve(actor(moderator), to_string(image.id))
      assert approved.id == image.id
      assert approved.approved
      assert Repo.reload!(image).approved
    end

    test "an admin approves an unapproved image" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, _} = Images.create_image_approve(actor(admin), to_string(image.id))
      assert Repo.reload!(image).approved
    end

    test "approving increments the uploader's image count" do
      moderator = moderator_user_fixture()
      uploader = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(approved: false, user_id: uploader.id)
      assert Repo.reload!(uploader).images_count == 0

      assert {:ok, _} = Images.create_image_approve(actor(moderator), to_string(image.id))
      assert Repo.reload!(uploader).images_count == 1
    end

    test "a successful approval writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, _} = Images.create_image_approve(actor(moderator), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Approve:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Approved image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, approved} = Images.create_image_approve(actor(moderator), image.id)
      assert approved.id == image.id
    end

    test "suggests verification when approval reaches the uploader's fifth image" do
      moderator = moderator_user_fixture()
      uploader = confirmed_user_fixture()
      rule_fixture(name: "Verification")

      uploader
      |> Ecto.Changeset.change(images_count: 4)
      |> Repo.update!()

      image = image_with_unique_tag_fixture(approved: false, user_id: uploader.id)

      assert {:ok, approved} = Images.create_image_approve(actor(moderator), image.id)
      assert approved.approved
      assert Repo.reload!(uploader).images_count == 5

      assert %Report{reported_user_id: uploader_id, reason: reason, system: true} =
               Repo.one!(from report in Report, where: report.reported_user_id == ^uploader.id)

      assert uploader_id == uploader.id

      assert reason ==
               "User has uploaded enough approved images to be considered for verification."
    end

    test "an already-approved image returns a changeset error with no log or state change" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(approved: true)

      assert {:error, %{errors: [approved: {"must be false", []}]}} =
               Images.create_image_approve(actor(moderator), to_string(image.id))

      assert Repo.reload!(image).approved
      assert moderation_log_count() == 0
    end

    test "a regular user on an already-approved image is unauthorized" do
      # Authorization runs before the approved-state check, so a regular user
      # fails :approve and never reaches the approved-state validation.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(approved: true)

      assert Images.create_image_approve(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a regular user cannot approve an unapproved image and it stays unapproved" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)

      assert Images.create_image_approve(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      refute Repo.reload!(image).approved
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot approve an unapproved image" do
      image = image_with_unique_tag_fixture(approved: false)

      assert Images.create_image_approve(actor(), to_string(image.id)) == {:error, :unauthorized}
      refute Repo.reload!(image).approved
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.create_image_approve(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.create_image_approve(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_approve(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_approve(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "create_image_feature/2" do
    test "a moderator features a visible image, creating the feature row" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, %ImageFeature{} = feature} =
               Images.create_image_feature(actor(moderator), to_string(image.id))

      assert feature.image_id == image.id
      assert feature.user_id == moderator.id
      assert feature_row_count(image) == 1
    end

    test "an admin features a visible image" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, %ImageFeature{}} =
               Images.create_image_feature(actor(admin), to_string(image.id))

      assert feature_row_count(image) == 1
    end

    test "a successful feature writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.create_image_feature(actor(moderator), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Feature:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Featured image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, %ImageFeature{}} = Images.create_image_feature(actor(moderator), image.id)
      assert feature_row_count(image) == 1
    end

    test "a deleted image is rejected without a feature or log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Images.create_image_feature(actor(moderator), image.id)

      assert %{image: ["cannot be a deleted image"]} = errors_on(changeset)
      assert feature_row_count(image) == 0
      assert moderation_log_count() == 0
    end

    test "a regular user on a hidden image is unauthorized, not deleted" do
      # Authorization runs before the hidden-state check, so a regular user fails
      # :hide and never reaches the deleted branch.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.create_image_feature(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      assert feature_row_count(image) == 0
      assert moderation_log_count() == 0
    end

    test "a regular user cannot feature a visible image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.create_image_feature(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      assert feature_row_count(image) == 0
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot feature a visible image" do
      image = image_with_unique_tag_fixture()

      assert Images.create_image_feature(actor(), to_string(image.id)) == {:error, :unauthorized}
      assert feature_row_count(image) == 0
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.create_image_feature(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found and writes no log" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.create_image_feature(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_feature(actor(moderator), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      moderator = moderator_user_fixture()

      assert Images.create_image_feature(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "create_image_destroy/2" do
    test "an Image-admin role_map moderator destroys a hidden image, nulling the file" do
      moderator = role_moderator_fixture("Image")
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:ok, destroyed} = Images.create_image_destroy(actor(moderator), to_string(image.id))
      assert destroyed.id == image.id
      assert Repo.reload!(image).image == nil
    end

    test "an admin destroys a hidden image" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:ok, _} = Images.create_image_destroy(actor(admin), to_string(image.id))
      assert Repo.reload!(image).image == nil
    end

    test "a successful destroy writes an exact moderation log" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:ok, _} = Images.create_image_destroy(actor(admin), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == admin.id
      assert log.type == "Image.Destroy:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Hard-deleted image #{image.id}"
    end

    test "accepts an integer id" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:ok, destroyed} = Images.create_image_destroy(actor(admin), image.id)
      assert destroyed.id == image.id
      assert Repo.reload!(image).image == nil
    end

    test "a visible image is not deleted with the file intact and no log" do
      # The precondition requires a hidden image; a still-visible one is refused
      # before any change.
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: false)

      assert {:error, %Ecto.Changeset{}} =
               Images.create_image_destroy(actor(admin), to_string(image.id))

      assert Repo.reload!(image).image == image.image
      assert moderation_log_count() == 0
    end

    test "a plain moderator cannot destroy a hidden image and the file stays intact" do
      # :destroy needs an Image-admin role_map grant, which a plain moderator
      # lacks, so this is unauthorized even though the image is hidden.
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.create_image_destroy(actor(moderator), to_string(image.id)) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).image == image.image
      assert moderation_log_count() == 0
    end

    test "a plain moderator on a visible image is unauthorized, not not_deleted" do
      # Authorization runs before the hidden-state check, so a plain moderator
      # fails :destroy and never reaches the not_deleted branch.
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: false)

      assert Images.create_image_destroy(actor(moderator), to_string(image.id)) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a regular user cannot destroy a hidden image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.create_image_destroy(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      assert Repo.reload!(image).image == image.image
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot destroy a hidden image" do
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.create_image_destroy(actor(), to_string(image.id)) == {:error, :unauthorized}
      assert Repo.reload!(image).image == image.image
      assert moderation_log_count() == 0
    end

    test "an Image-admin role_map moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = role_moderator_fixture("Image")

      assert Images.create_image_destroy(actor(moderator), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.create_image_destroy(actor(admin), "2147483647") == {:error, :not_found}
      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      admin = admin_user_fixture()

      assert Images.create_image_destroy(actor(admin), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      admin = admin_user_fixture()

      assert Images.create_image_destroy(actor(admin), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "list_approval_queue/2" do
    test "a moderator gets the unapproved images, oldest first, with tags preloaded" do
      approved = image_with_unique_tag_fixture(approved: true)
      first = image_with_unique_tag_fixture(approved: false)
      second = image_with_unique_tag_fixture(approved: false)

      assert {:ok, page} =
               Images.list_approval_queue(actor(moderator_user_fixture()), @approval_pagination)

      assert %Scrivener.Page{} = page

      ids = Enum.map(page.entries, & &1.id)
      assert first.id in ids
      assert second.id in ids
      refute approved.id in ids

      # Oldest first: the ids come back ascending.
      assert ids == Enum.sort(ids)

      entry = Enum.find(page.entries, &(&1.id == first.id))
      assert Ecto.assoc_loaded?(entry.tags)
    end

    test "an admin gets the approval queue" do
      image = image_with_unique_tag_fixture(approved: false)

      assert {:ok, page} =
               Images.list_approval_queue(actor(admin_user_fixture()), @approval_pagination)

      assert image.id in Enum.map(page.entries, & &1.id)
    end

    test "a regular user is not authorized" do
      assert Images.list_approval_queue(actor(confirmed_user_fixture()), @approval_pagination) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Images.list_approval_queue(actor(), @approval_pagination) == {:error, :unauthorized}
    end
  end
end
