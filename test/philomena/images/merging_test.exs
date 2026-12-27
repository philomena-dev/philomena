defmodule Philomena.Images.MergingTest do
  use Philomena.DataCase, async: true

  import Philomena.ImageHelpers
  import Philomena.GalleriesFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.CommissionsFixtures

  alias Philomena.Events
  alias Philomena.Multi
  alias Philomena.Comments
  alias Philomena.Galleries.Interaction
  alias Philomena.Images
  alias Philomena.Notifications.ImageMergeNotification
  alias Philomena.Images.Image

  describe "merge_image/4 gallery migration" do
    test "replaces the source image with the target image, retaining position" do
      moderator = user_fixture()
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      filler = image_with_unique_tag_fixture()
      gallery = gallery_fixture(user_fixture())
      gallery_image_fixture(gallery, filler)
      gallery_image_fixture(gallery, source)

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      # The source image's interaction was repointed in place.
      assert %{position: 1} =
               Repo.get_by(Interaction, gallery_id: gallery.id, image_id: target.id)

      refute Repo.get_by(Interaction, gallery_id: gallery.id, image_id: source.id)
      assert Repo.reload!(gallery).image_count == 2
    end

    test "only removes the source image from a gallery already containing the target" do
      moderator = user_fixture()
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      gallery = gallery_fixture(user_fixture())
      gallery_image_fixture(gallery, source)
      gallery_image_fixture(gallery, target)

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      # The target keeps its own interaction; the source's is simply deleted.
      assert [%{image_id: target_id, position: 1}] =
               Repo.all(where(Interaction, gallery_id: ^gallery.id))

      assert target_id == target.id
      assert Repo.reload!(gallery).image_count == 1
    end
  end

  describe "merge image notifications" do
    test "notifies only source subscribers and clears on viewing the retained image" do
      moderator = user_fixture()
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      source_subscriber = confirmed_user_fixture()
      target_subscriber = confirmed_user_fixture()
      shared_subscriber = confirmed_user_fixture()

      for subscriber <- [source_subscriber, shared_subscriber] do
        {:ok, _} = Images.create_subscription(source, subscriber)
      end

      for subscriber <- [target_subscriber, shared_subscriber] do
        {:ok, _} = Images.create_subscription(target, subscriber)
      end

      assert {:ok, _} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      notifications = Repo.all(ImageMergeNotification)

      assert Enum.sort(Enum.map(notifications, & &1.user_id)) ==
               Enum.sort([source_subscriber.id, shared_subscriber.id])

      assert Enum.all?(notifications, fn notification ->
               notification.source_id == source.id and notification.target_id == target.id
             end)

      assert {:ok, _} = Images.create_image_read(actor(source_subscriber), target.id)
      refute merge_notification?(target, source_subscriber)
      assert merge_notification?(target, shared_subscriber)
    end
  end

  describe "merge_image/4 target updates" do
    test "moves commission sheets and item examples from the source to the target" do
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      other = image_with_unique_tag_fixture()
      commission = commission_fixture(user_fixture(), sheet_image_id: source.id)
      another_commission = commission_fixture(user_fixture(), sheet_image_id: source.id)
      other_commission = commission_fixture(user_fixture(), sheet_image_id: other.id)
      first = commission_item_fixture(commission, example_image_id: source.id)
      second = commission_item_fixture(other_commission, example_image_id: source.id)
      unrelated = commission_item_fixture(commission, example_image_id: other.id)

      assert {:ok, _} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator_user_fixture())
               |> Multi.transact()

      assert Repo.reload!(commission).sheet_image_id == target.id
      assert Repo.reload!(another_commission).sheet_image_id == target.id
      assert Repo.reload!(other_commission).sheet_image_id == other.id
      assert Repo.reload!(first).example_image_id == target.id
      assert Repo.reload!(second).example_image_id == target.id
      assert Repo.reload!(unrelated).example_image_id == other.id
    end

    test "a failed merge leaves commission sheets and item examples on the source" do
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      commission = commission_fixture(user_fixture(), sheet_image_id: source.id)
      item = commission_item_fixture(commission, example_image_id: source.id)

      assert {:error, :abort, :failed, _} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator_user_fixture())
               |> Multi.run(:abort, fn _, _ -> {:error, :failed} end)
               |> Multi.transact()

      assert Repo.reload!(commission).sheet_image_id == source.id
      assert Repo.reload!(item).example_image_id == source.id
    end

    test "broadcasts the merged image and its target after commit" do
      moderator = user_fixture()
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      :ok = Events.subscribe_events()
      source_id = source.id
      target_id = target.id

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      assert_receive %Events.ImageMerge{
        image: %Image{id: ^source_id},
        duplicate_of_image: %Image{id: ^target_id}
      }
    end

    test "combines the source image's sources into the target image" do
      moderator = user_fixture()
      source = image_with_unique_tag_fixture(sources: ["https://example.com/source"])
      target = image_with_unique_tag_fixture(sources: ["https://example.com/target"])

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      assert Enum.sort(source_urls(target)) == [
               "https://example.com/source",
               "https://example.com/target"
             ]
    end

    test "migrates the earliest first_seen_at to the target image" do
      moderator = user_fixture()
      source_first_seen_at = ~U[2020-01-01 00:00:00Z]
      target_first_seen_at = ~U[2021-01-01 00:00:00Z]
      source = image_with_unique_tag_fixture(first_seen_at: source_first_seen_at)
      target = image_with_unique_tag_fixture(first_seen_at: target_first_seen_at)

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      assert Repo.reload!(target).first_seen_at == source_first_seen_at
    end

    test "adds the source image's comments that are not destroyed to the target's count" do
      moderator = moderator_user_fixture()
      source = image_with_unique_tag_fixture()
      target = image_with_unique_tag_fixture()
      comment_fixture(target)
      comment_fixture(source)
      destroyed = comment_fixture(source)

      {:ok, _} =
        Comments.create_comment_hide(actor(moderator), source.id, destroyed.id, %{
          "deletion_reason" => "Spam"
        })

      {:ok, _} = Comments.create_comment_delete(actor(moderator), source.id, destroyed.id)

      assert {:ok, _result} =
               Multi.new()
               |> Images.put_merge_image(source, target, moderator)
               |> Multi.transact()

      assert Repo.reload!(target).comments_count == 2
    end
  end
end
