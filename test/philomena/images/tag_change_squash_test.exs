defmodule Philomena.Images.TagChangeSquashTest do
  use Philomena.DataCase, async: false

  # Squashing deletes the search documents of emptied tag changes.
  @moduletag :search

  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.TagChangesFixtures
  import Philomena.TagsFixtures

  alias Philomena.Images
  alias Philomena.TagChanges.TagChange

  describe "create_image_tag_change_squash/2" do
    test "removes canceled rows across deletion batches" do
      base_tags = "safe, base one, base two"
      image = image_fixture(tags: base_tags)
      moderator = actor(moderator_user_fixture())
      added_tags = Enum.map_join(1..1_001, ", ", &"squash batch tag #{&1}")
      tag_input = base_tags <> ", " <> added_tags

      assert {:ok, _} =
               Images.update_image_tags(moderator, image.id, %{
                 "old_tag_input" => base_tags,
                 "tag_input" => tag_input
               })

      assert {:ok, _} =
               Images.update_image_tags(moderator, image.id, %{
                 "old_tag_input" => tag_input,
                 "tag_input" => base_tags
               })

      assert Repo.aggregate(from(c in TagChange, where: c.image_id == ^image.id), :count) == 2
      assert {:ok, _} = Images.create_image_tag_change_squash(moderator, image.id)
      refute Repo.exists?(from c in TagChange, where: c.image_id == ^image.id)
      assert {:ok, _} = Images.create_image_tag_change_squash(moderator, image.id)
    end

    test "cancels a removal and revert, preserving the original tag change" do
      image = image_fixture(tags: "safe, base one, base two")
      tag = tag_fixture()
      user = moderator_user_fixture()
      contributor = user_fixture()
      first = create_tag_change!(image, tag, contributor, true)
      removed = create_tag_change!(image, tag, user, false)
      reverted = create_tag_change!(image, tag, user, true)

      assert {:ok, _} = Images.create_image_tag_change_squash(actor(user), image.id)
      assert Repo.get!(TagChange, first.id) == first
      refute Repo.get(TagChange, removed.id)
      refute Repo.get(TagChange, reverted.id)
      assert {:ok, _} = Images.create_image_tag_change_squash(actor(user), image.id)
    end

    test "preserves the unmatched part of a batch" do
      image = image_fixture(tags: "safe, base one, base two")
      user = moderator_user_fixture()
      tag = tag_fixture()
      kept = tag_fixture()

      {:ok, _} =
        Images.update_image_tags(actor(user), image.id, %{
          "old_tag_input" => "safe, base one, base two",
          "tag_input" => "safe, base one, base two, #{tag.name}, #{kept.name}"
        })

      batch = Repo.one!(from c in TagChange, where: c.image_id == ^image.id)
      removed = create_tag_change!(image, tag, user, false)

      assert {:ok, _} = Images.create_image_tag_change_squash(actor(user), image.id)
      refute Repo.get(TagChange, removed.id)
      remaining = Repo.get!(TagChange, batch.id) |> Repo.preload(:tag_change_tags)
      assert Enum.map(remaining.tag_change_tags, & &1.tag_id) == [kept.id]
    end
  end
end
