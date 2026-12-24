defmodule Philomena.Images.LargeBatchTagsTest do
  # This stress test can exhaust the sandbox query timeout under concurrent writes.
  use Philomena.DataCase, async: false

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images
  alias Philomena.Images.Tagging
  alias Philomena.TagChanges
  alias Philomena.TagChanges.TagChange
  alias Philomena.TagChanges.TagChangeTag
  alias Philomena.Tags.Tag

  describe "large batch tag changes" do
    @tag timeout: 120_000
    test "batch tagging and reversion preserve pairs beyond the parameter limit" do
      actor = actor(admin_user_fixture())
      tags = for _ <- 1..128, do: tag_fixture()
      images = for _ <- 1..256, do: image_fixture(tags: "")
      image_ids = Enum.map(images, & &1.id)
      tag_names = Enum.map_join(tags, ", ", & &1.name)
      attributes = %{user_id: actor.user.id, ip: actor.ip, fingerprint: actor.fingerprint}

      # 32k pairs requires 65k parameters in a single values query
      assert {:ok, %{succeeded: 256, failed: 0}} =
               Images.update_batch_tags(actor, %{image_ids: image_ids, tag_list: tag_names})

      assert Repo.aggregate(Tagging, :count) == 32_768
      assert Repo.aggregate(TagChangeTag, :count) == 32_768
      assert Enum.all?(Repo.all(Tag), &(&1.images_count == 256))

      ids = Repo.all(from c in TagChange, select: c.id)
      assert {:ok, _} = TagChanges.revert_for_worker(ids, attributes)
      assert Repo.aggregate(Tagging, :count) == 0
      assert Repo.aggregate(TagChangeTag, :count) == 65_536
      assert Enum.all?(Repo.all(Tag), &(&1.images_count == 0))

      # Exercise insertion side of reversion
      removal_ids = Repo.all(from c in TagChange, where: c.id not in ^ids, select: c.id)
      assert {:ok, _} = TagChanges.revert_for_worker(removal_ids, attributes)
      assert Repo.aggregate(Tagging, :count) == 32_768

      removed_names = Enum.map_join(tags, ", ", &("-" <> &1.name))

      assert {:ok, %{succeeded: 256, failed: 0}} =
               Images.update_batch_tags(actor, %{image_ids: image_ids, tag_list: removed_names})

      assert Repo.aggregate(Tagging, :count) == 0
      assert Repo.aggregate(TagChangeTag, :count) == 131_072
      assert Enum.all?(Repo.all(Tag), &(&1.images_count == 0))
    end
  end
end
