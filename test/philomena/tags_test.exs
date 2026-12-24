defmodule Philomena.TagsTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.FiltersFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Tags
  alias Philomena.Tags.Implication
  alias Philomena.Tags.Tag
  alias Philomena.Tags.TagDetail
  alias Philomena.ModerationLogs.Paths
  alias Philomena.Multi

  @pagination %{page_number: 1, page_size: 25}

  @limit Tag.name_length_limit()

  describe "list_tags_by_ids/1" do
    test "loads matching tags and omits unknown IDs" do
      first = tag_fixture(name: "bulk first")
      second = tag_fixture(name: "bulk second")

      loaded = Tags.list_tags_by_ids([first.id, 2_147_483_647, second.id])

      assert Enum.sort(Enum.map(loaded, & &1.id)) == Enum.sort([first.id, second.id])
    end
  end

  describe "query_tags/3" do
    test "a malformed query returns the rejected query form" do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Tags.query_tags(actor(), %{"query" => "("}, @pagination)

      assert %{query: [message]} = errors_on(changeset)
      assert is_binary(message)
    end
  end

  describe "show_tag_page/2" do
    test "an aliased tag reports the tag it is aliased into" do
      target = tag_fixture(name: "load page target")

      aliased =
        tag_fixture()
        |> Ecto.Changeset.change(aliased_tag_id: target.id)
        |> Repo.update!()

      assert {:aliased_to, %Tag{} = returned} =
               Tags.show_tag_page(actor(), image_search_scope(), aliased.slug)

      assert returned.id == aliased.id
      assert returned.aliased_tag.id == target.id
    end

    test "an unknown slug is not-found for every viewer" do
      assert Tags.show_tag_page(actor(), image_search_scope(), "nonexistent-tag") ==
               {:error, :not_found}

      user = confirmed_user_fixture()

      assert Tags.show_tag_page(actor(user), image_search_scope(), "nonexistent-tag") ==
               {:error, :not_found}

      moderator = moderator_user_fixture()

      assert Tags.show_tag_page(actor(moderator), image_search_scope(), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "show_tag/2 and load_canonical_tag/2" do
    test "the representation loader preserves an alias while the canonical loader resolves it" do
      target = tag_fixture(name: "canonical target")

      aliased =
        tag_fixture(name: "canonical alias")
        |> Ecto.Changeset.change(aliased_tag_id: target.id)
        |> Repo.update!()

      assert {:ok, %Tag{id: alias_id, aliased_tag: %Tag{id: target_id}}} =
               Tags.show_tag(actor(), aliased.slug)

      assert alias_id == aliased.id
      assert target_id == target.id

      assert {:ok, %Tag{id: canonical_id}} = Tags.load_canonical_tag(actor(), aliased.slug)
      assert canonical_id == target.id
    end

    test "missing and malformed locators are not found" do
      assert Tags.show_tag(actor(), "missing") == {:error, :not_found}
      assert Tags.show_tag(actor(), nil) == {:error, :not_found}
      assert Tags.load_canonical_tag(actor(), nil) == {:error, :not_found}
    end
  end

  describe "edit_tag/3" do
    test "a moderator loads the tag paired with its edit changeset" do
      tag = tag_fixture()

      assert {:ok, {%Tag{} = loaded, %Ecto.Changeset{} = changeset}} =
               Tags.edit_tag(actor(moderator_user_fixture()), tag.slug)

      assert loaded.id == tag.id
      assert changeset.data.id == tag.id
    end

    test "anonymous and regular users are unauthorized" do
      tag = tag_fixture()

      assert Tags.edit_tag(actor(), tag.slug) == {:error, :unauthorized}

      assert Tags.edit_tag(actor(confirmed_user_fixture()), tag.slug) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.edit_tag(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.edit_tag(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "update_tag/3" do
    test "a moderator updates the tag and writes a moderation log" do
      tag = tag_fixture()

      assert {:ok, %Tag{} = updated} =
               Tags.update_tag(actor(moderator_user_fixture()), tag.slug, %{
                 "category" => "rating"
               })

      assert updated.id == tag.id
      assert Repo.reload!(tag).category == "rating"

      log = only_moderation_log!()
      assert log.type == "Tag:update"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Updated details on tag '#{tag.name}'"
    end

    test "a category outside the allowed list is a rejected changeset and writes no log" do
      tag = tag_fixture()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Tags.update_tag(actor(moderator_user_fixture()), tag.slug, %{"category" => "bogus"})

      refute changeset.valid?
      assert Repo.reload!(tag).category == tag.category
      assert moderation_log_count() == 0
    end

    test "updating to another allowed category succeeds and writes a log" do
      tag = tag_fixture()

      assert {:ok, %Tag{}} =
               Tags.update_tag(actor(moderator_user_fixture()), tag.slug, %{
                 "category" => "species"
               })

      assert Repo.reload!(tag).category == "species"
      assert only_moderation_log!().type == "Tag:update"
    end

    test "rejects aliased tags in the implied-tag list" do
      tag = tag_fixture(name: "implied list source")
      implied_tag = tag_fixture(name: "implied list alias")
      canonical_tag = tag_fixture(name: "implied list canonical")

      implied_tag
      |> Ecto.Changeset.change(aliased_tag_id: canonical_tag.id)
      |> Repo.update!()

      assert {:error, changeset} =
               Tags.update_tag(actor(moderator_user_fixture()), tag.slug, %{
                 "implied_tag_list" => implied_tag.name
               })

      assert %{implied_tag_list: ["contains aliased tags"]} = errors_on(changeset)
      refute Repo.exists?(from implication in Implication, where: implication.tag_id == ^tag.id)
      assert moderation_log_count() == 0
    end

    test "anonymous and regular users are unauthorized and change nothing" do
      tag = tag_fixture()

      assert Tags.update_tag(actor(), tag.slug, %{"category" => "rating"}) ==
               {:error, :unauthorized}

      assert Tags.update_tag(actor(confirmed_user_fixture()), tag.slug, %{"category" => "rating"}) ==
               {:error, :unauthorized}

      assert Repo.reload!(tag).category == tag.category
      assert moderation_log_count() == 0
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.update_tag(actor(admin_user_fixture()), "nonexistent-tag", %{
               "category" => "rating"
             }) ==
               {:error, :not_found}

      assert Tags.update_tag(actor(moderator_user_fixture()), "nonexistent-tag", %{
               "category" => "rating"
             }) == {:error, :not_found}
    end
  end

  describe "delete_tag/2" do
    test "an admin queues the deletion and writes a moderation log" do
      tag = tag_fixture()

      assert {:ok, %Tag{} = deleted} = Tags.delete_tag(actor(admin_user_fixture()), tag.slug)
      assert deleted.id == tag.id
      # Deletion is performed asynchronously by the worker; the row is still
      # present synchronously.
      assert Repo.get(Tag, tag.id)

      log = only_moderation_log!()
      assert log.type == "Tag:delete"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Deleted tag '#{tag.name}'"
    end

    test "a plain moderator lacks :delete and is unauthorized" do
      tag = tag_fixture()

      assert Tags.delete_tag(actor(moderator_user_fixture()), tag.slug) == {:error, :unauthorized}
      assert Repo.get(Tag, tag.id)
      assert moderation_log_count() == 0
    end

    test "anonymous and regular users are unauthorized" do
      tag = tag_fixture()

      assert Tags.delete_tag(actor(), tag.slug) == {:error, :unauthorized}
      assert Tags.delete_tag(actor(confirmed_user_fixture()), tag.slug) == {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.delete_tag(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.delete_tag(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "list_tag_details/2" do
    test "a moderator gets the spoilering/hiding filters and watching users" do
      tag = tag_fixture()

      spoiler_owner = confirmed_user_fixture()
      hide_owner = confirmed_user_fixture()
      spoiler_filter = filter_fixture(spoiler_owner, %{spoilered_tag_list: tag.name})
      hide_filter = filter_fixture(hide_owner, %{hidden_tag_list: tag.name})

      watcher =
        confirmed_user_fixture()
        |> Ecto.Changeset.change(watched_tag_ids: [tag.id])
        |> Repo.update!()

      assert {:ok, %TagDetail{} = detail} =
               Tags.list_tag_details(actor(moderator_user_fixture()), tag.slug)

      assert detail.tag.id == tag.id
      assert Enum.map(detail.filters_spoilering, & &1.id) == [spoiler_filter.id]
      assert Enum.map(detail.filters_hiding, & &1.id) == [hide_filter.id]
      assert Enum.map(detail.users_watching, & &1.id) == [watcher.id]
    end

    test "a fresh tag has empty usage lists" do
      tag = tag_fixture()

      assert {:ok, detail} = Tags.list_tag_details(actor(moderator_user_fixture()), tag.slug)
      assert detail.filters_spoilering == []
      assert detail.filters_hiding == []
      assert detail.users_watching == []
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.list_tag_details(actor(), "nonexistent-tag") == {:error, :not_found}

      assert Tags.list_tag_details(actor(confirmed_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.list_tag_details(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "edit_tag_image/2" do
    test "loads only the spoiler-image form dependencies" do
      tag = tag_fixture()

      assert {:ok, {%Tag{} = loaded, %Ecto.Changeset{}}} =
               Tags.edit_tag_image(actor(moderator_user_fixture()), tag.slug)

      assert loaded.id == tag.id
      assert Ecto.assoc_loaded?(loaded.implied_tags)
      refute Ecto.assoc_loaded?(loaded.aliases)
    end
  end

  describe "update_tag_image/3" do
    test "a moderator uploads the spoiler image and writes a moderation log" do
      tag = tag_fixture()

      assert {:ok, %Tag{} = updated} =
               Tags.update_tag_image(
                 actor(moderator_user_fixture()),
                 tag.slug,
                 media_png_upload()
               )

      assert updated.id == tag.id
      reloaded = Repo.reload!(tag)
      assert reloaded.image
      assert reloaded.image_mime_type == "image/png"

      log = only_moderation_log!()
      assert log.type == "Tag.Image:update"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Updated image on tag '#{tag.name}'"
    end

    test "an upload with no file is a rejected changeset and writes no log" do
      tag = tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Tags.update_tag_image(actor(moderator_user_fixture()), tag.slug, nil)

      assert moderation_log_count() == 0
    end

    test "anonymous and regular users are unauthorized" do
      tag = tag_fixture()

      assert Tags.update_tag_image(actor(), tag.slug, media_png_upload()) ==
               {:error, :unauthorized}

      assert Tags.update_tag_image(
               actor(confirmed_user_fixture()),
               tag.slug,
               media_png_upload()
             ) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.update_tag_image(
               actor(admin_user_fixture()),
               "nonexistent-tag",
               media_png_upload()
             ) == {:error, :not_found}

      assert Tags.update_tag_image(
               actor(moderator_user_fixture()),
               "nonexistent-tag",
               media_png_upload()
             ) == {:error, :not_found}
    end
  end

  describe "delete_tag_image/2" do
    test "a moderator removes the spoiler image and writes a moderation log" do
      tag =
        tag_fixture()
        |> Ecto.Changeset.change(image: "2024/1/1/abc.png")
        |> Repo.update!()

      assert {:ok, %Tag{} = updated} =
               Tags.delete_tag_image(actor(moderator_user_fixture()), tag.slug)

      assert updated.id == tag.id
      assert Repo.reload!(tag).image == nil

      log = only_moderation_log!()
      assert log.type == "Tag.Image:delete"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Removed image on tag '#{tag.name}'"
    end

    test "anonymous and regular users are unauthorized" do
      tag = tag_fixture()

      assert Tags.delete_tag_image(actor(), tag.slug) == {:error, :unauthorized}

      assert Tags.delete_tag_image(actor(confirmed_user_fixture()), tag.slug) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.delete_tag_image(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.delete_tag_image(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "create_tag_reindex/2" do
    test "an admin queues the reindex and gets the tag back" do
      tag = tag_fixture()

      assert {:ok, %Tag{} = returned} =
               Tags.create_tag_reindex(actor(admin_user_fixture()), tag.slug)

      assert returned.id == tag.id
      # No moderation log is written for a reindex.
      assert moderation_log_count() == 0
    end

    test "a plain moderator lacks :alias and is unauthorized" do
      tag = tag_fixture()

      assert Tags.create_tag_reindex(actor(moderator_user_fixture()), tag.slug) ==
               {:error, :unauthorized}
    end

    test "anonymous and regular users are unauthorized" do
      tag = tag_fixture()

      assert Tags.create_tag_reindex(actor(), tag.slug) == {:error, :unauthorized}

      assert Tags.create_tag_reindex(actor(confirmed_user_fixture()), tag.slug) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.create_tag_reindex(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.create_tag_reindex(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "create_tag_watch/2 and delete_tag_watch/2" do
    test "a signed-in user watches then unwatches a tag" do
      user = confirmed_user_fixture()
      tag = tag_fixture()

      assert {:ok, %Philomena.Users.User{} = watching} =
               Tags.create_tag_watch(actor(user), tag.slug)

      assert watching.watched_tag_ids == [tag.id]
      assert Repo.reload!(user).watched_tag_ids == [tag.id]

      assert {:ok, %Philomena.Users.User{}} = Tags.delete_tag_watch(actor(watching), tag.slug)
      assert Repo.reload!(user).watched_tag_ids == []
    end

    test "watching and unwatching an alias uses its canonical tag" do
      user = confirmed_user_fixture()
      canonical = tag_fixture(name: "watched canonical")

      alias_tag =
        tag_fixture(name: "watched alias")
        |> Ecto.Changeset.change(aliased_tag_id: canonical.id)
        |> Repo.update!()

      assert {:ok, watching} = Tags.create_tag_watch(actor(user), alias_tag.slug)
      assert watching.watched_tag_ids == [canonical.id]

      assert {:ok, _} = Tags.delete_tag_watch(actor(watching), alias_tag.slug)
      assert Repo.reload!(user).watched_tag_ids == []
    end

    test "unwatching a tag that is not watched is an idempotent success" do
      user = confirmed_user_fixture()
      tag = tag_fixture()

      assert {:ok, %Philomena.Users.User{}} = Tags.delete_tag_watch(actor(user), tag.slug)
      assert Repo.reload!(user).watched_tag_ids == []
    end

    test "an unknown slug is not-found for both watch and unwatch" do
      user = confirmed_user_fixture()

      assert Tags.create_tag_watch(actor(user), "nonexistent-tag") == {:error, :not_found}
      assert Tags.delete_tag_watch(actor(user), "nonexistent-tag") == {:error, :not_found}
    end
  end

  describe "write access parity" do
    test "form loaders and their matching mutations reject a banned staff actor" do
      admin = admin_user_fixture()
      banned_actor = actor(admin, ban: %{})
      tag = tag_fixture(name: "banned tag source")
      target = tag_fixture(name: "banned tag target")

      assert Tags.edit_tag(banned_actor, tag.slug) == {:error, :ban}
      assert Tags.edit_tag_image(banned_actor, tag.slug) == {:error, :ban}
      assert Tags.edit_tag_alias(banned_actor, tag.slug) == {:error, :ban}

      assert Tags.update_tag(banned_actor, tag.slug, %{}) == {:error, :ban}
      assert Tags.update_tag_image(banned_actor, tag.slug, nil) == {:error, :ban}
      assert Tags.delete_tag_image(banned_actor, tag.slug) == {:error, :ban}

      assert Tags.update_tag_alias(banned_actor, tag.slug, %{"target_tag" => target.name}) ==
               {:error, :ban}

      assert Tags.delete_tag_alias(banned_actor, tag.slug) == {:error, :ban}
      assert Tags.create_tag_reindex(banned_actor, tag.slug) == {:error, :ban}
      assert Tags.delete_tag(banned_actor, tag.slug) == {:error, :ban}
      assert moderation_log_count() == 0
    end
  end

  describe "put_copy_tags/3" do
    test "copies only missing integer tag ids and increments their counters exactly once" do
      source = image_fixture(tags: "copy shared, copy source only")
      target = image_fixture(tags: "copy shared")

      shared =
        Repo.get_by!(Tag, name: "copy shared")
        |> Ecto.Changeset.change(images_count: 2)
        |> Repo.update!()

      source_only =
        Repo.get_by!(Tag, name: "copy source only")
        |> Ecto.Changeset.change(images_count: 1)
        |> Repo.update!()

      assert {:ok, %{copied_tag_ids: [copied_id]}} =
               Multi.new()
               |> Tags.put_copy_tags(source, target)
               |> Multi.transact()

      assert copied_id == source_only.id
      assert Repo.reload!(shared).images_count == 2
      assert Repo.reload!(source_only).images_count == 2

      target_tag_ids =
        target
        |> Repo.preload(:tags, force: true)
        |> Map.fetch!(:tags)
        |> Enum.map(& &1.id)
        |> Enum.sort()

      assert target_tag_ids == Enum.sort([shared.id, source_only.id])
    end
  end

  describe "Tag.creation_changeset/2 name length limit" do
    test "accepts a name of exactly the limit" do
      name = String.duplicate("a", @limit)

      assert {:ok, %Tag{name: ^name}} =
               %Tag{} |> Tag.creation_changeset(%{name: name}) |> Repo.insert()
    end

    test "rejects a name over the limit" do
      name = String.duplicate("a", @limit + 1)

      assert {:error, changeset} =
               %Tag{} |> Tag.creation_changeset(%{name: name}) |> Repo.insert()

      assert %{name: ["should be at most #{@limit} byte(s)"]} == errors_on(changeset)
    end

    test "counts bytes, not characters" do
      # 130 characters of "é" (2 bytes each in UTF-8) = 260 bytes
      name = String.duplicate("é", 130)

      assert {:error, changeset} =
               %Tag{} |> Tag.creation_changeset(%{name: name}) |> Repo.insert()

      assert %{name: [_message]} = errors_on(changeset)
    end
  end

  describe "parse_tag_list/1" do
    test "drops names over the limit and keeps the rest" do
      oversized = String.duplicate("a", @limit + 1)

      assert Tag.parse_tag_list("safe, #{oversized}, cute") == ["safe", "cute"]
    end

    test "keeps names of exactly the limit" do
      name = String.duplicate("a", @limit)

      assert Tag.parse_tag_list(name) == [name]
    end
  end

  describe "put_canonicalize_tag_name_sets/2" do
    test "creates more new tags than fit in one PostgreSQL statement" do
      names = for n <- 1..6_000, do: "bulk new tag #{n}"
      existing = tag_fixture(name: hd(names))

      assert {:ok, %{new_tags: {5_999, inserted}, canonical_tags: %{tags: tags}}} =
               Multi.new()
               |> Tags.put_canonicalize_tag_name_sets([
                 {:tags, names, allow_insert_new?: true}
               ])
               |> Multi.transact()

      assert length(inserted) == 5_999
      assert MapSet.new(Enum.map(tags, & &1.name)) == MapSet.new(names)
      assert Enum.any?(tags, &(&1.id == existing.id))
      assert Repo.aggregate(Tag, :count) == 6_000
    end

    test "does not create tags by default" do
      name = unique_tag_name()

      assert {:ok, %{canonical_tags: %{tags: []}}} =
               Multi.new()
               |> Tags.put_canonicalize_tag_name_sets([{:tags, [name], []}])
               |> Multi.transact()

      assert Repo.get_by(Tag, name: name) == nil
    end

    test "creates tags when requested and filters oversized names" do
      oversized = String.duplicate("a", @limit + 1)
      tag_names = Tag.parse_tag_list("safe, #{oversized}")

      assert {:ok, %{canonical_tags: %{tags: [%Tag{name: "safe"}]}}} =
               Multi.new()
               |> Tags.put_canonicalize_tag_name_sets([
                 {:tags, tag_names, allow_insert_new?: true}
               ])
               |> Multi.transact()

      assert Repo.get_by(Tag, name: oversized) == nil
    end
  end
end
