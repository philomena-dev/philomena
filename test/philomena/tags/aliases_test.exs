defmodule Philomena.Tags.AliasesTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Tags
  alias Philomena.Tags.Implication
  alias Philomena.Tags.Tag
  alias Philomena.ModerationLogs.Paths
  alias Philomena.Multi

  describe "edit_tag_alias/2" do
    test "an admin loads the tag paired with its edit changeset" do
      tag = tag_fixture()

      assert {:ok, {%Tag{} = loaded, %Ecto.Changeset{}}} =
               Tags.edit_tag_alias(actor(admin_user_fixture()), tag.slug)

      assert loaded.id == tag.id
    end

    test "a plain moderator lacks :alias and is unauthorized" do
      tag = tag_fixture()

      assert Tags.edit_tag_alias(actor(moderator_user_fixture()), tag.slug) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.edit_tag_alias(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.edit_tag_alias(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "update_tag_alias/3" do
    test "an admin aliases the tag into the target and writes a moderation log" do
      target = tag_fixture(name: "alias context target")
      tag = tag_fixture()

      assert {:ok, %Tag{} = aliased} =
               Tags.update_tag_alias(actor(admin_user_fixture()), tag.slug, %{
                 "target_tag" => target.name
               })

      assert aliased.id == tag.id
      assert Repo.reload!(tag).aliased_tag_id == target.id

      log = only_moderation_log!()
      assert log.type == "Tag.Alias:update"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Aliased tag '#{tag.name}' into '#{target.name}'"
    end

    test "aliasing into an unknown target is a changeset error and writes no log" do
      tag = tag_fixture()

      assert {:error, changeset} =
               Tags.update_tag_alias(actor(admin_user_fixture()), tag.slug, %{
                 "target_tag" => "no such tag"
               })

      assert %{aliased_tag: ["does not exist"]} = errors_on(changeset)

      assert Repo.reload!(tag).aliased_tag_id == nil
      assert moderation_log_count() == 0
    end

    test "accepts atom-keyed form attributes" do
      target = tag_fixture(name: "atom alias target")
      tag = tag_fixture(name: "atom alias source")

      assert {:ok, %Tag{aliased_tag_id: target_id}} =
               Tags.update_tag_alias(actor(admin_user_fixture()), tag.slug, %{
                 target_tag: target.name
               })

      assert target_id == target.id
    end

    test "rejects self-aliases and tags that already have incoming aliases" do
      admin = actor(admin_user_fixture())
      tag = tag_fixture(name: "alias conflict source")

      assert {:error, self_changeset} =
               Tags.update_tag_alias(admin, tag.slug, %{"target_tag" => tag.name})

      assert %{aliased_tag: [_message]} = errors_on(self_changeset)

      _incoming =
        tag_fixture(name: "incoming alias")
        |> Ecto.Changeset.change(aliased_tag_id: tag.id)
        |> Repo.update!()

      target = tag_fixture(name: "alias conflict target")

      assert {:error, incoming_changeset} =
               Tags.update_tag_alias(admin, tag.slug, %{"target_tag" => target.name})

      assert %{tag: [_message]} = errors_on(incoming_changeset)
    end

    test "rejects aliasing a tag that is implied by another tag" do
      admin = actor(admin_user_fixture())
      parent = tag_fixture(name: "implied parent")
      source = tag_fixture(name: "implied source")
      target = tag_fixture(name: "implied target")

      parent
      |> Repo.preload(:implied_tags)
      |> Tag.changeset(%{"implied_tag_list" => source.name}, [source])
      |> Repo.update!()

      assert {:error, changeset} =
               Tags.update_tag_alias(admin, source.slug, %{"target_tag" => target.name})

      assert %{tag: ["is implied by other tags and cannot be aliased"]} = errors_on(changeset)
      assert Repo.reload!(source).aliased_tag_id == nil
    end

    test "a plain moderator lacks :alias and is unauthorized" do
      target = tag_fixture(name: "alias mod target")
      tag = tag_fixture()

      assert Tags.update_tag_alias(actor(moderator_user_fixture()), tag.slug, %{
               "target_tag" => target.name
             }) ==
               {:error, :unauthorized}

      assert Repo.reload!(tag).aliased_tag_id == nil
    end

    test "anonymous and regular users are unauthorized" do
      target = tag_fixture(name: "alias anon target")
      tag = tag_fixture()

      assert Tags.update_tag_alias(actor(), tag.slug, %{"target_tag" => target.name}) ==
               {:error, :unauthorized}

      assert Tags.update_tag_alias(actor(confirmed_user_fixture()), tag.slug, %{
               "target_tag" => target.name
             }) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.update_tag_alias(actor(admin_user_fixture()), "nonexistent-tag", %{
               "target_tag" => "x"
             }) ==
               {:error, :not_found}

      assert Tags.update_tag_alias(actor(moderator_user_fixture()), "nonexistent-tag", %{
               "target_tag" => "x"
             }) ==
               {:error, :not_found}
    end
  end

  describe "delete_tag_alias/2" do
    test "an admin queues a dealias and writes a moderation log" do
      target = tag_fixture(name: "dealias context target")

      tag =
        tag_fixture()
        |> Ecto.Changeset.change(aliased_tag_id: target.id)
        |> Repo.update!()

      assert {:ok, %Tag{} = returned} =
               Tags.delete_tag_alias(actor(admin_user_fixture()), tag.slug)

      assert returned.id == tag.id
      assert Repo.reload!(tag).aliased_tag_id == nil

      log = only_moderation_log!()
      assert log.type == "Tag.Alias:delete"
      assert log.subject_path == Paths.tag_path(tag)
      assert log.body == "Dealiased tag '#{tag.name}'"
    end

    test "a plain moderator lacks :alias and is unauthorized" do
      tag = tag_fixture()

      assert Tags.delete_tag_alias(actor(moderator_user_fixture()), tag.slug) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a tag that is not aliased is rejected before audit or queueing" do
      tag = tag_fixture()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Tags.delete_tag_alias(actor(admin_user_fixture()), tag.slug)

      assert %{aliased_tag: ["is not aliased"]} = errors_on(changeset)
      assert moderation_log_count() == 0
    end

    test "an unknown slug is not-found before authorization" do
      assert Tags.delete_tag_alias(actor(admin_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}

      assert Tags.delete_tag_alias(actor(moderator_user_fixture()), "nonexistent-tag") ==
               {:error, :not_found}
    end
  end

  describe "replace_aliases_in_implied_tags!/0" do
    test "replaces aliased implied tags and avoids duplicate canonical relationships" do
      parent = tag_fixture(name: "repair parent")
      alias_tag = tag_fixture(name: "repair alias")
      canonical = tag_fixture(name: "repair canonical")
      other = tag_fixture(name: "repair other")

      alias_tag
      |> Ecto.Changeset.change(aliased_tag_id: canonical.id)
      |> Repo.update!()

      Repo.insert_all(Implication, [
        %{tag_id: parent.id, implied_tag_id: alias_tag.id},
        %{tag_id: parent.id, implied_tag_id: canonical.id},
        %{tag_id: parent.id, implied_tag_id: other.id}
      ])

      assert :ok = Tags.replace_aliases_in_implied_tags!()

      implication_ids =
        parent
        |> Repo.preload(:implied_tags, force: true)
        |> Map.fetch!(:implied_tags)
        |> Enum.map(& &1.id)
        |> Enum.sort()

      assert implication_ids == Enum.sort([canonical.id, other.id])
    end

    test "does nothing when no implied tag is aliased" do
      parent = tag_fixture(name: "repair untouched parent")
      implied = tag_fixture(name: "repair untouched implied")

      Repo.insert_all(Implication, [%{tag_id: parent.id, implied_tag_id: implied.id}])

      assert :ok = Tags.replace_aliases_in_implied_tags!()

      assert [loaded] =
               parent
               |> Repo.preload(:implied_tags, force: true)
               |> Map.fetch!(:implied_tags)

      assert loaded.id == implied.id
    end
  end

  describe "put_lock_tag_alias_families/2" do
    test "returns the requested tags and their complete alias families" do
      canonical = tag_fixture(name: unique_tag_name())
      alias_tag = tag_fixture(name: unique_tag_name())

      alias_tag =
        alias_tag
        |> Ecto.Changeset.change(aliased_tag_id: canonical.id)
        |> Repo.update!()

      assert {:ok, %{tags: tags, tag_alias_families: families}} =
               Multi.new()
               |> Tags.put_lock_tag_alias_families([alias_tag.id, canonical.id])
               |> Multi.transact()

      assert MapSet.new(Enum.map(tags, & &1.id)) == MapSet.new([alias_tag.id, canonical.id])

      for tag_id <- [alias_tag.id, canonical.id] do
        assert families[tag_id].canonical_id == canonical.id

        assert MapSet.new(families[tag_id].tag_ids) ==
                 MapSet.new([alias_tag.id, canonical.id])
      end
    end
  end
end
