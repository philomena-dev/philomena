defmodule Philomena.Images.BatchTagsTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImageHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.TagsFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.TagChanges.TagChange
  alias Philomena.Tags.Tag

  describe "update_batch_tags/2" do
    test "an admin adds a tag to matched images and logs against their own profile" do
      # A letters-only name keeps the profile subject_path identical to
      # "/profiles/<slug>" with no percent-encoding.
      admin = admin_user_fixture(%{name: "batchtagger"})
      actor = actor(admin)
      tag_fixture(%{name: "batchadd"})
      image = image_fixture(tags: "safe")

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{tag_list: "batchadd", image_ids: [image.id]})

      assert result == %{succeeded: 1, failed: 0}
      assert "batchadd" in image_tag_names(image)

      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, _result} =
               Images.update_batch_tags(actor, %{tag_list: "-batchadd", image_ids: [image.id]})

      assert_receive %Events.ImageBatchUpdate{
        image_ids: [^image_id],
        added_tag_names: [],
        removed_tag_names: ["batchadd"]
      }

      log = Repo.one!(from log in ModerationLog, order_by: [desc: log.id], limit: 1)
      assert log.user_id == admin.id
      assert log.type == "Admin.Batch.Tag:update"
      assert log.subject_path == "/profiles/#{admin.slug}"
      assert log.body == "Batch tagged '-batchadd' on 1 images"
    end

    test "an admin removes a tag from matched images" do
      actor = actor(admin_user_fixture())
      image = image_fixture(tags: "safe, removeme")

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{tag_list: "-removeme", image_ids: [image.id]})

      assert result == %{succeeded: 1, failed: 0}
      refute "removeme" in image_tag_names(image)
    end

    test "canonicalizes aliases for additions and removals" do
      actor = actor(admin_user_fixture())
      canonical = tag_fixture(name: unique_tag_name())

      alias_tag =
        tag_fixture(name: unique_tag_name())
        |> Ecto.Changeset.change(aliased_tag_id: canonical.id)
        |> Repo.update!()

      image = image_fixture()

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{tag_list: alias_tag.name, image_ids: [image.id]})

      assert result == %{succeeded: 1, failed: 0}
      assert canonical.name in image_tag_names(image)
      refute alias_tag.name in image_tag_names(image)

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{
                 tag_list: "-#{alias_tag.name}",
                 image_ids: [image.id]
               })

      assert result == %{succeeded: 1, failed: 0}
      refute canonical.name in image_tag_names(image)
    end

    test "a moderator with a Tag batch_update grant is authorized" do
      user = %{confirmed_user_fixture() | role_map: %{"Tag" => %{"batch_update" => []}}}
      tag_fixture(%{name: "batchadd"})
      image = image_fixture(tags: "safe")

      assert {:ok, result} =
               Images.update_batch_tags(actor(user), %{
                 tag_list: "batchadd",
                 image_ids: [image.id]
               })

      assert result == %{succeeded: 1, failed: 0}
    end

    test "a batch tag grant does not allow changes to inaccessible hidden images" do
      user = %{confirmed_user_fixture() | role_map: %{"Tag" => %{"batch_update" => []}}}
      visible = image_fixture(tags: "safe, removeme")
      hidden = image_fixture(tags: "safe, removeme", hidden_from_users: true)
      added = tag_fixture(name: "batchadd")
      :ok = Events.subscribe_events()

      assert {:ok, %{succeeded: 1, failed: 1}} =
               Images.update_batch_tags(actor(user), %{
                 tag_list: "batchadd, -removeme",
                 image_ids: [hidden.id, visible.id]
               })

      assert "batchadd" in image_tag_names(visible)
      refute "removeme" in image_tag_names(visible)
      refute "batchadd" in image_tag_names(hidden)
      assert "removeme" in image_tag_names(hidden)
      assert Repo.get!(Tag, added.id).images_count == 1
      refute Repo.exists?(from change in TagChange, where: change.image_id == ^hidden.id)
      assert only_moderation_log!().body == "Batch tagged 'batchadd, -removeme' on 1 images"

      assert_receive %Events.ImageBatchUpdate{
        image_ids: [image_id],
        added_tag_names: ["batchadd"],
        removed_tag_names: ["removeme"]
      }

      assert image_id == visible.id
    end

    test "an assistant with image visibility and batch tag grants can update hidden images" do
      user = %{
        confirmed_user_fixture()
        | role: "assistant",
          role_map: %{"Tag" => %{"batch_update" => []}, "Image" => %{"moderator" => []}}
      }

      hidden = image_fixture(hidden_from_users: true)
      added = tag_fixture(name: "batchadd")

      assert {:ok, %{succeeded: 1, failed: 0}} =
               Images.update_batch_tags(actor(user), %{
                 tag_list: added.name,
                 image_ids: [hidden.id]
               })

      assert added.name in image_tag_names(hidden)
      assert Repo.get!(Tag, added.id).images_count == 0
    end

    test "a plain moderator is not authorized" do
      image = image_fixture(tags: "safe")

      assert Images.update_batch_tags(
               actor(moderator_user_fixture()),
               %{tag_list: "batchadd", image_ids: [image.id]}
             ) ==
               {:error, :unauthorized}
    end

    test "a regular user is not authorized" do
      image = image_fixture(tags: "safe")

      assert Images.update_batch_tags(
               actor(confirmed_user_fixture()),
               %{tag_list: "batchadd", image_ids: [image.id]}
             ) ==
               {:error, :unauthorized}
    end

    test "an anonymous actor is not authorized" do
      image = image_fixture(tags: "safe")

      assert Images.update_batch_tags(actor(), %{tag_list: "batchadd", image_ids: [image.id]}) ==
               {:error, :unauthorized}
    end

    test "an unknown-but-castable id lands in failed, not succeeded" do
      actor = actor(admin_user_fixture())
      tag_fixture(%{name: "batchadd"})
      image = image_fixture(tags: "safe")

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{
                 tag_list: "batchadd",
                 image_ids: [image.id, 2_147_483_647]
               })

      assert result == %{succeeded: 1, failed: 1}
    end

    test "processes image IDs in chunks of 1,000" do
      actor = actor(admin_user_fixture())
      tag_fixture(%{name: "batchadd"})
      :ok = Events.subscribe_events()

      image_ids = Enum.to_list(2_000_000_000..2_000_001_000)

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{tag_list: "batchadd", image_ids: image_ids})

      assert result == %{succeeded: 0, failed: 1_001}
      assert moderation_log_count() == 2

      assert_receive %Events.ImageBatchUpdate{
        image_ids: [],
        added_tag_names: ["batchadd"],
        removed_tag_names: []
      }

      assert_receive %Events.ImageBatchUpdate{
        image_ids: [],
        added_tag_names: ["batchadd"],
        removed_tag_names: []
      }
    end

    test "a non-castable id returns the form changeset" do
      actor = actor(admin_user_fixture())
      tag_fixture(%{name: "batchadd"})
      image = image_fixture(tags: "safe")

      assert {:error, %Ecto.Changeset{} = changeset} =
               Images.update_batch_tags(actor, %{
                 tag_list: "batchadd",
                 image_ids: [image.id, "abc"]
               })

      assert changeset.errors[:image_ids]
    end

    test "the log counts only the images the batch matched" do
      actor = actor(admin_user_fixture())
      tag_fixture(%{name: "batchadd"})
      image = image_fixture(tags: "safe")

      assert {:ok, %{succeeded: 1, failed: 1}} =
               Images.update_batch_tags(actor, %{
                 tag_list: "batchadd",
                 image_ids: [image.id, 2_147_483_647]
               })

      log = only_moderation_log!()
      assert log.body == "Batch tagged 'batchadd' on 1 images"
    end

    test "an admin updates hidden images without including them in tag image counts" do
      actor = actor(admin_user_fixture())
      visible = image_fixture()
      hidden = image_fixture(hidden_from_users: true)
      tag_fixture(%{name: "batchhiddentag"})

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{
                 tag_list: "batchhiddentag",
                 image_ids: [hidden.id, visible.id]
               })

      assert result == %{succeeded: 2, failed: 0}
      assert "batchhiddentag" in image_tag_names(hidden)
      assert "batchhiddentag" in image_tag_names(visible)
      assert Repo.get_by!(Tag, name: "batchhiddentag").images_count == 1

      assert {:ok, result} =
               Images.update_batch_tags(actor, %{
                 tag_list: "-batchhiddentag",
                 image_ids: [hidden.id]
               })

      assert result == %{succeeded: 1, failed: 0}
      refute "batchhiddentag" in image_tag_names(hidden)
      assert "batchhiddentag" in image_tag_names(visible)
      assert Repo.get_by!(Tag, name: "batchhiddentag").images_count == 1
    end
  end
end
