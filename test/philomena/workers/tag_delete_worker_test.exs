defmodule Philomena.Workers.TagDeleteJobTest do
  use Philomena.DataCase, async: false
  use Patch

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures

  alias Philomena.Workers.TagDeleteJob
  alias Philomena.TagChanges.TagChange
  alias Philomena.TagChanges.TagChangeTag
  alias Philomena.Tags.Tag
  alias PhilomenaQuery.Search

  defp tag_ids(image) do
    image
    |> Repo.preload(:tags, force: true)
    |> Map.fetch!(:tags)
    |> Enum.map(& &1.id)
  end

  test "the delete worker removes the tag and its image taggings" do
    patch(Search, :delete_documents, :ok)
    patch(Search, :reindex, :ok)

    tag = tag_fixture(name: "worker delete tag")
    image = image_fixture(tags: "safe, #{tag.name}")

    assert :ok = TagDeleteJob.perform(%Oban.Job{args: %{"tag_id" => tag.id}})

    assert Repo.get(Tag, tag.id) == nil
    refute tag.id in tag_ids(image)
  end

  test "the delete worker removes the tag from history and drops emptied tag changes" do
    patch(Search, :delete_documents, :ok)

    tag = tag_fixture(name: "worker delete history tag")
    other_tag = tag_fixture(name: "worker kept history tag")
    image = image_fixture()
    attribution = actor()

    insert_tag_change! = fn tags ->
      tag_change =
        Repo.insert!(%TagChange{
          image_id: image.id,
          ip: attribution.ip,
          fingerprint: attribution.fingerprint
        })

      for tag <- tags do
        Repo.insert!(%TagChangeTag{tag_change_id: tag_change.id, tag_id: tag.id, added: true})
      end

      tag_change
    end

    emptied = insert_tag_change!.([tag])
    retained = insert_tag_change!.([tag, other_tag])
    unrelated = insert_tag_change!.([])

    assert :ok = TagDeleteJob.perform(%Oban.Job{args: %{"tag_id" => tag.id}})

    refute Repo.get(TagChange, emptied.id)
    emptied_id = emptied.id
    retained_id = retained.id
    unrelated_id = unrelated.id

    bulk_deletions =
      Search
      |> history()
      |> Enum.flat_map(fn
        {:delete_documents, [args, TagChange]} -> args
        _ -> []
      end)

    assert emptied_id in bulk_deletions
    refute retained_id in bulk_deletions
    refute unrelated_id in bulk_deletions
    assert Repo.get(TagChange, retained.id)
    assert Repo.get(TagChange, unrelated.id)
    refute Repo.get_by(TagChangeTag, tag_id: tag.id)
    assert Repo.get_by(TagChangeTag, tag_change_id: retained.id, tag_id: other_tag.id)
  end
end
