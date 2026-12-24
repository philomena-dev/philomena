defmodule Philomena.TagWorkersTest do
  use Philomena.DataCase, async: true

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.ArtistLinksFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias Philomena.ArtistLinks.ArtistLink
  alias Philomena.Workers.TagAliasJob
  alias Philomena.Tags

  defp tag_ids(image) do
    image
    |> Repo.preload(:tags, force: true)
    |> Map.fetch!(:tags)
    |> Enum.map(& &1.id)
  end

  test "the alias worker moves image taggings to the target tag" do
    source = tag_fixture(name: "worker alias source")
    target = tag_fixture(name: "worker alias target")
    image = image_fixture(tags: "safe, #{source.name}")

    source
    |> Ecto.Changeset.change(aliased_tag_id: target.id)
    |> Repo.update!()

    assert :ok =
             TagAliasJob.perform(%Oban.Job{
               args: %{"tag_id" => source.id, "target_tag_id" => target.id}
             })

    ids = tag_ids(image)
    assert target.id in ids
    refute source.id in ids
    assert Repo.reload!(source).aliased_tag_id == target.id
  end

  test "the alias worker moves visible image counts from source to target" do
    source = tag_fixture(name: "worker visible count source")
    target = tag_fixture(name: "worker visible count target")
    _image = image_fixture(tags: source.name)

    source = source |> Ecto.Changeset.change(images_count: 1) |> Repo.update!()
    target = target |> Ecto.Changeset.change(images_count: 0) |> Repo.update!()

    source
    |> Ecto.Changeset.change(aliased_tag_id: target.id)
    |> Repo.update!()

    assert :ok =
             TagAliasJob.perform(%Oban.Job{
               args: %{"tag_id" => source.id, "target_tag_id" => target.id}
             })

    assert Repo.reload!(source).images_count == 0
    assert Repo.reload!(target).images_count == 1
  end

  test "the alias worker reindexes the target and both tags when the source has no images" do
    source = tag_fixture(name: "worker empty alias source")
    target = tag_fixture(name: "worker empty alias target")

    source
    |> Ecto.Changeset.change(aliased_tag_id: target.id)
    |> Repo.update!()

    assert :ok =
             TagAliasJob.perform(%Oban.Job{
               args: %{"tag_id" => source.id, "target_tag_id" => target.id}
             })

    assert_enqueued(worker: Philomena.Workers.TagReindexJob, args: %{tag_id: target.id})

    assert_enqueued(
      worker: Philomena.Workers.IndexJob,
      args: %{module: "Tags", column: "id", condition: [source.id, target.id]}
    )
  end

  test "the alias worker does not count hidden images when moving taggings" do
    source = tag_fixture(name: "worker hidden count source")
    target = tag_fixture(name: "worker hidden count target")
    _image = image_fixture(tags: source.name, hidden_from_users: true)

    source = source |> Ecto.Changeset.change(images_count: 0) |> Repo.update!()
    target = target |> Ecto.Changeset.change(images_count: 0) |> Repo.update!()

    source
    |> Ecto.Changeset.change(aliased_tag_id: target.id)
    |> Repo.update!()

    assert :ok =
             TagAliasJob.perform(%Oban.Job{
               args: %{"tag_id" => source.id, "target_tag_id" => target.id}
             })

    assert Repo.reload!(source).images_count == 0
    assert Repo.reload!(target).images_count == 0
  end

  test "aliasing deletes conflicting artist links before the worker runs" do
    admin = admin_user_fixture()
    user = confirmed_user_fixture()
    source = tag_fixture(name: "artist:worker alias source")
    target = tag_fixture(name: "artist:worker alias target")
    uri = "https://example.com/artist"

    source_link = artist_link_fixture(user, source, %{"uri" => uri})
    target_link = artist_link_fixture(user, target, %{"uri" => uri})

    assert {:ok, _tag} =
             Tags.update_tag_alias(
               actor(admin),
               source.slug,
               %{"target_tag" => target.name}
             )

    refute Repo.get(ArtistLink, source_link.id)
    assert Repo.get!(ArtistLink, target_link.id).tag_id == target.id
    assert Repo.reload!(source).aliased_tag_id == target.id
  end
end
