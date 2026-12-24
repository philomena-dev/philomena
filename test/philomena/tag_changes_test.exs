defmodule Philomena.TagChangesTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.TagsFixtures
  import Philomena.TagChangesFixtures

  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.ModerationLogs.Paths
  alias Philomena.TagChanges
  alias Philomena.TagChanges.TagChange

  @pagination %{page_number: 1, page_size: 25}

  defp image_tag_names(image) do
    image
    |> Repo.preload(:tags, force: true)
    |> Map.fetch!(:tags)
    |> Enum.map(& &1.name)
  end

  describe "actor-scoped history reads" do
    test "invalid global query and sort input return a nil target and rejected changeset" do
      assert {:error, nil, %Ecto.Changeset{valid?: false} = changeset} =
               TagChanges.list_tag_changes(
                 actor(),
                 %{"sf" => "unknown", "sd" => "up"},
                 @pagination
               )

      assert "is invalid" in errors_on(changeset).sf
      assert "is invalid" in errors_on(changeset).sd

      assert {:error, nil, %Ecto.Changeset{valid?: false} = changeset} =
               TagChanges.list_tag_changes(actor(), %{"tcq" => "("}, @pagination)

      assert errors_on(changeset).tcq != []
    end

    test "invalid queries retain the resolved resource and submitted form" do
      user = confirmed_user_fixture()
      image = image_fixture()
      tag = tag_fixture()
      moderator = actor(moderator_user_fixture())
      params = %{"tcq" => "(", "sf" => "tag_count", "sd" => "asc"}

      assert {:error, loaded_image, %Ecto.Changeset{params: ^params}} =
               TagChanges.list_image_tag_changes(actor(), image.id, params, @pagination)

      assert loaded_image.id == image.id

      assert {:error, loaded_tag, %Ecto.Changeset{params: ^params}} =
               TagChanges.list_tag_tag_changes(actor(), tag.slug, params, @pagination)

      assert loaded_tag.id == tag.id

      assert {:error, loaded_user, %Ecto.Changeset{params: ^params}} =
               TagChanges.list_user_tag_changes(actor(), user.slug, params, @pagination)

      assert loaded_user.id == user.id

      assert {:error, %Postgrex.INET{address: {203, 0, 113, 1}}, %Ecto.Changeset{params: ^params}} =
               TagChanges.list_ip_tag_changes(moderator, "203.0.113.1", params, @pagination)

      assert {:error, "d015c342859dde3", %Ecto.Changeset{params: ^params}} =
               TagChanges.list_fingerprint_tag_changes(
                 moderator,
                 " D015C342859DDE3 ",
                 params,
                 @pagination
               )
    end

    test "missing resource targets are not found before search" do
      assert TagChanges.list_image_tag_changes(actor(), "not-an-id", %{}, @pagination) ==
               {:error, :not_found}

      assert TagChanges.list_image_tag_changes(actor(), "2147483647", %{}, @pagination) ==
               {:error, :not_found}

      assert TagChanges.list_tag_tag_changes(actor(), "no-such-tag", %{}, @pagination) ==
               {:error, :not_found}

      assert TagChanges.list_user_tag_changes(actor(), "no-such-user", %{}, @pagination) ==
               {:error, :not_found}
    end
  end

  describe "delete_tag_change/2" do
    test "denies an anonymous actor" do
      {_image, tc} = tag_change_fixture(confirmed_user_fixture())

      assert TagChanges.delete_tag_change(actor(), "#{tc.id}") == {:error, :unauthorized}
      assert Repo.get(TagChange, tc.id)
    end

    test "denies a regular user" do
      {_image, tc} = tag_change_fixture(confirmed_user_fixture())

      assert TagChanges.delete_tag_change(actor(confirmed_user_fixture()), "#{tc.id}") ==
               {:error, :unauthorized}

      assert Repo.get(TagChange, tc.id)
    end

    test "a well-formed id naming no row is not found" do
      assert TagChanges.delete_tag_change(actor(moderator_user_fixture()), "123456789") ==
               {:error, :not_found}
    end

    test "an id that cannot name a row is not found" do
      moderator = moderator_user_fixture()

      assert TagChanges.delete_tag_change(actor(moderator), "not-an-integer") ==
               {:error, :not_found}

      assert TagChanges.delete_tag_change(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "create_tag_change_revert/2" do
    test "denies an anonymous actor" do
      assert TagChanges.create_tag_change_revert(actor(), ["1"]) == {:error, :unauthorized}
    end

    test "denies a regular user before looking at the ids" do
      # Authorization comes first, as it did when it was a plug: a bad ids
      # shape from an unprivileged user is still unauthorized.
      user_actor = actor(confirmed_user_fixture())

      assert TagChanges.create_tag_change_revert(user_actor, ["1"]) == {:error, :unauthorized}
      assert TagChanges.create_tag_change_revert(user_actor, "42") == {:error, :unauthorized}
    end

    test "a moderator reverts the listed changes and a moderation log is written" do
      moderator = moderator_user_fixture()
      {image, tc} = tag_change_fixture(confirmed_user_fixture())

      assert "added test tag" in image_tag_names(image)

      assert {:ok, [%TagChange{}]} =
               TagChanges.create_tag_change_revert(actor(moderator), %{"ids" => ["#{tc.id}"]})

      # Reverting the change removes the two tags it had added.
      names = image_tag_names(image)
      refute "added test tag" in names
      refute "other added tag" in names
      assert "safe" in names

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "TagChange.Revert:create"
      # Slug encoding (e.g. `@` → `%40`) is pinned in the Paths tests.
      assert log.subject_path == Paths.profile_path(moderator)
      assert log.body == "Reverted 1 tag changes"
    end

    test "an empty list is a successful reversion of zero changes" do
      assert {:ok, []} =
               TagChanges.create_tag_change_revert(actor(moderator_user_fixture()), %{ids: []})

      assert only_moderation_log!().body == "Reverted 0 tag changes"
    end

    test "reverting an already-reverted change is safe" do
      moderator = actor(moderator_user_fixture())
      {image, tag_change} = tag_change_fixture(confirmed_user_fixture())

      assert {:ok, [%TagChange{}]} =
               TagChanges.create_tag_change_revert(moderator, %{ids: [tag_change.id]})

      assert {:ok, [%TagChange{}]} =
               TagChanges.create_tag_change_revert(moderator, %{ids: [tag_change.id]})

      names = image_tag_names(image)
      refute "added test tag" in names
      refute "other added tag" in names
      assert "safe" in names
    end

    test "a non-list ids value from a moderator is invalid" do
      assert {:error, %Ecto.Changeset{} = changeset} =
               TagChanges.create_tag_change_revert(actor(moderator_user_fixture()), %{
                 "ids" => "42"
               })

      assert changeset.errors[:ids]

      assert Repo.aggregate(ModerationLog, :count) == 0
    end

    test "a list containing a malformed id is invalid before reversion" do
      assert {:error, %Ecto.Changeset{} = changeset} =
               TagChanges.create_tag_change_revert(actor(moderator_user_fixture()), %{
                 "ids" => ["not-an-id"]
               })

      assert changeset.errors[:ids]

      assert Repo.aggregate(ModerationLog, :count) == 0
    end

    test "reversion does not duplicate a source tagging" do
      user = admin_user_fixture()
      source = tag_fixture(name: unique_tag_name())
      target = tag_fixture(name: unique_tag_name())
      image = image_fixture(tags: "safe, base one, base two, #{source.name}")
      removed_change = create_tag_change!(image, source, user, false)
      _later_add = create_tag_change!(image, source, user, true)

      source
      |> Ecto.Changeset.change(aliased_tag_id: target.id, images_count: 1)
      |> Repo.update!()

      initial_change_count = Repo.aggregate(TagChange, :count)

      assert {:ok, [_]} =
               TagChanges.create_tag_change_revert(actor(user), %{ids: [removed_change.id]})

      assert Repo.aggregate(TagChange, :count) == initial_change_count
    end
  end

  describe "full_revert_*_tag_changes/2" do
    test "denies an anonymous actor" do
      assert TagChanges.create_user_tag_change_revert(actor(), "user") == {:error, :unauthorized}

      assert TagChanges.create_ip_tag_change_revert(actor(), "203.0.113.1") ==
               {:error, :unauthorized}

      assert TagChanges.create_fingerprint_tag_change_revert(actor(), "c1774") ==
               {:error, :unauthorized}
    end

    test "denies a regular user before looking at the target" do
      user_actor = actor(confirmed_user_fixture())

      assert TagChanges.create_user_tag_change_revert(user_actor, "user") ==
               {:error, :unauthorized}

      assert TagChanges.create_ip_tag_change_revert(user_actor, "203.0.113.1") ==
               {:error, :unauthorized}

      assert TagChanges.create_fingerprint_tag_change_revert(user_actor, "c1774") ==
               {:error, :unauthorized}
    end

    test "a moderator enqueues a reversion for a user and the log names them" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()

      assert {:ok, result} =
               TagChanges.create_user_tag_change_revert(actor(moderator), target.slug)

      assert result.id == target.id

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "TagChange.FullRevert:create"
      assert log.subject_path == Paths.profile_path(target)
      assert log.body == "Reverted all tag changes for user #{target.name}"
    end

    test "a missing user profile is not found" do
      assert TagChanges.create_user_tag_change_revert(
               actor(moderator_user_fixture()),
               "missing"
             ) == {:error, :not_found}
    end

    test "a moderator enqueues a reversion for an ip" do
      assert {:ok, "203.0.113.9"} =
               TagChanges.create_ip_tag_change_revert(
                 actor(moderator_user_fixture()),
                 "203.0.113.9"
               )

      log = only_moderation_log!()
      assert log.type == "TagChange.FullRevert:create"
      assert log.subject_path == "/ip_profiles/203.0.113.9"
      assert log.body == "Reverted all tag changes for ip 203.0.113.9"
    end

    test "a moderator enqueues a reversion for a fingerprint" do
      assert {:ok, "c1774"} =
               TagChanges.create_fingerprint_tag_change_revert(
                 actor(moderator_user_fixture()),
                 "c1774"
               )

      log = only_moderation_log!()
      assert log.subject_path == "/fingerprint_profiles/c1774"
      assert log.body == "Reverted all tag changes for fingerprint c1774"
    end

    test "invalid targets are not found" do
      assert TagChanges.create_user_tag_change_revert(
               actor(moderator_user_fixture()),
               "not-a-user"
             ) ==
               {:error, :not_found}

      assert TagChanges.create_ip_tag_change_revert(actor(moderator_user_fixture()), "not-an-ip") ==
               {:error, :not_found}

      assert TagChanges.create_fingerprint_tag_change_revert(
               actor(moderator_user_fixture()),
               "invalid"
             ) == {:error, :not_found}

      assert Repo.aggregate(ModerationLog, :count) == 0
    end
  end

  describe "wipe_user_attribution!/3" do
    test "replaces the user's IP and fingerprint and queues the rows for reindexing" do
      user = confirmed_user_fixture()
      {_image, tag_change} = tag_change_fixture(user)
      {_image, other_change} = tag_change_fixture(confirmed_user_fixture())
      wipe_ip = %Postgrex.INET{address: {127, 0, 1, 1}, netmask: 32}

      assert TagChanges.wipe_user_attribution!(user.id, wipe_ip, "ffff") == :ok

      assert %TagChange{ip: ^wipe_ip, fingerprint: "ffff"} = Repo.reload!(tag_change)
      refute Repo.reload!(other_change).fingerprint == "ffff"

      assert_enqueued(
        worker: Philomena.Workers.IndexJob,
        args: %{module: "TagChanges", column: "id", condition: [tag_change.id]}
      )
    end
  end
end
