defmodule Philomena.Images.SourcesTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImageHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.SourceChangesFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.SourceChanges.SourceChange
  alias Philomena.Images.Image

  @ban actor_ban()

  defp source_change_count(image) do
    Repo.aggregate(from(s in SourceChange, where: s.image_id == ^image.id), :count)
  end

  # Controller-shaped attrs adding a single source with no prior sources.
  defp add_source_attrs(url) do
    %{"old_sources" => %{}, "sources" => %{"0" => %{"source" => url}}}
  end

  # Controller-shaped attrs adding `count` distinct sources.
  defp many_source_attrs(count) do
    sources =
      Map.new(0..(count - 1), fn i ->
        {to_string(i), %{"source" => "https://example.com/#{i}"}}
      end)

    %{"old_sources" => %{}, "sources" => sources}
  end

  describe "delete_image_source_history/2" do
    test "a moderator clears the source history and source_url and gets the image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(source_url: "https://example.com/artwork")
      source_change_fixture(image)
      source_change_fixture(image)
      assert source_change_count(image) == 2

      assert {:ok, cleared} =
               Images.delete_image_source_history(actor(moderator), to_string(image.id))

      assert cleared.id == image.id

      reloaded = Repo.reload!(image)
      assert reloaded.source_url == nil
      assert source_change_count(image) == 0
    end

    test "an admin clears the source history and source_url" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture(source_url: "https://example.com/artwork")
      source_change_fixture(image)

      assert {:ok, cleared} =
               Images.delete_image_source_history(actor(admin), to_string(image.id))

      assert cleared.id == image.id

      reloaded = Repo.reload!(image)
      assert reloaded.source_url == nil
      assert source_change_count(image) == 0
    end

    test "a regular user cannot clear the history and it stays intact" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(source_url: "https://example.com/artwork")
      source_change_fixture(image)

      assert Images.delete_image_source_history(actor(user), to_string(image.id)) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(image)
      assert reloaded.source_url == "https://example.com/artwork"
      assert source_change_count(image) == 1
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot clear the history and it stays intact" do
      # A nil actor fails the :hide authorization on the loaded image, so this is
      # a clean unauthorized rather than a crash.
      image = image_with_unique_tag_fixture(source_url: "https://example.com/artwork")
      source_change_fixture(image)

      assert Images.delete_image_source_history(actor(), to_string(image.id)) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(image)
      assert reloaded.source_url == "https://example.com/artwork"
      assert source_change_count(image) == 1
      assert moderation_log_count() == 0
    end

    test "a successful clear writes an exact moderation log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.delete_image_source_history(actor(moderator), to_string(image.id))

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.SourceHistory:delete"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Deleted source history for image #{image.id}"
    end

    test "accepts an integer id" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, cleared} = Images.delete_image_source_history(actor(moderator), image.id)
      assert cleared.id == image.id
    end

    test "a moderator with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      moderator = moderator_user_fixture()

      assert Images.delete_image_source_history(actor(moderator), "2147483647") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an admin with an unknown well-formed id is not found" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()

      assert Images.delete_image_source_history(actor(admin), "2147483647") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Images.delete_image_source_history(actor(moderator), "not-a-number") ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, ahead of any authorization.
      moderator = moderator_user_fixture()

      assert Images.delete_image_source_history(actor(moderator), "99999999999999999999") ==
               {:error, :not_found}
    end
  end

  describe "update_image_sources/3" do
    test "broadcasts source and rendered image updates after persistence for an approved image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, _result} =
               Images.update_image_sources(
                 actor(user),
                 image.id,
                 add_source_attrs("https://example.test/source")
               )

      assert_receive %Events.ImageSourceUpdate{
        image_id: ^image_id,
        added_sources: ["https://example.test/source"],
        removed_sources: []
      }

      assert_receive %Events.ImageUpdate{image: %Image{id: ^image_id}}
    end

    test "does not broadcast source and rendered image updates for an unapproved image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(approved: false)
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, _result} =
               Images.update_image_sources(
                 actor(user),
                 image.id,
                 add_source_attrs("https://example.test/source")
               )

      refute_receive %Events.ImageSourceUpdate{image_id: ^image_id}
      refute_receive %Events.ImageUpdate{image: %Image{id: ^image_id}}
    end

    test "a signed-in actor adds a source, recording an attributed change and bumping stats" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, result} =
               Images.update_image_sources(
                 actor(user),
                 to_string(image.id),
                 add_source_attrs("https://example.com/art")
               )

      assert result.image.id == image.id
      assert result.source_change_count == 1

      change =
        Repo.one!(
          from s in SourceChange, where: s.image_id == ^image.id, preload: :source_change_sources
        )

      assert change.user_id == user.id

      assert [%{source_url: "https://example.com/art", added: true}] =
               change.source_change_sources

      assert Repo.reload!(user).metadata_updates_count == 1
    end

    test "records only the effective additions and removals as one attributed edit" do
      user = confirmed_user_fixture()
      actor = actor(user)
      old = "https://example.com/old"
      kept = "https://example.com/kept"
      image = image_with_unique_tag_fixture(sources: [old, kept])

      attrs = %{
        old_sources: [%{source: old}],
        sources: [
          %{source: kept},
          %{source: "https://example.com/a"},
          %{source: "https://example.com/b"}
        ]
      }

      assert {:ok, %{source_change_count: 1}} =
               Images.update_image_sources(actor, image.id, attrs)

      change =
        Repo.one!(
          from s in SourceChange, where: s.image_id == ^image.id, preload: :source_change_sources
        )

      assert change.user_id == user.id
      assert change.ip == actor.ip
      assert change.fingerprint == actor.fingerprint

      assert Enum.map(change.source_change_sources, &{&1.source_url, &1.added}) == [
               {"https://example.com/a", true},
               {"https://example.com/b", true},
               {old, false}
             ]

      assert Repo.reload!(user).metadata_updates_count == 1
    end

    test "an anonymous fingerprinted actor records a change with no user" do
      image = image_with_unique_tag_fixture()

      assert {:ok, _result} =
               Images.update_image_sources(
                 actor(nil, ip: random_ip()),
                 to_string(image.id),
                 add_source_attrs("https://example.com/anon")
               )

      change =
        Repo.one!(
          from s in SourceChange, where: s.image_id == ^image.id, preload: :source_change_sources
        )

      assert [%{source_url: "https://example.com/anon", added: true}] =
               change.source_change_sources

      assert change.user_id == nil
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, result} =
               Images.update_image_sources(
                 actor(user),
                 image.id,
                 add_source_attrs("https://example.com/i")
               )

      assert result.image.id == image.id
    end

    test "a banned actor is rejected before any loading, even with a garbage id" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.update_image_sources(
               actor,
               "not-a-number",
               add_source_attrs("https://x.test")
             ) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.update_image_sources(
               actor,
               "not-a-number",
               add_source_attrs("https://x.test")
             ) ==
               {:error, :unauthorized}
    end

    test "a hidden image is unauthorized and records no change" do
      # edit_metadata requires a non-hidden image, so a hidden one fails
      # authorization for a signed-in actor.
      user = confirmed_user_fixture()
      hidden = hidden_image_fixture()

      assert Images.update_image_sources(
               actor(user),
               to_string(hidden.id),
               add_source_attrs("https://x.test")
             ) == {:error, :unauthorized}

      assert source_change_count(hidden) == 0
    end

    test "more than 15 sources is a changeset error with no change recorded" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_sources(
                 actor(user),
                 to_string(image.id),
                 many_source_attrs(16)
               )

      assert source_change_count(image) == 0
    end

    test "an invalid source URL returns an image-backed changeset" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(sources: ["https://example.com/existing"])

      assert {:error, %Ecto.Changeset{data: %Image{} = changeset_image} = changeset} =
               Images.update_image_sources(
                 actor(user),
                 image.id,
                 %{
                   "old_sources" => %{},
                   "sources" => %{"0" => %{"source" => "not-a-url"}}
                 }
               )

      assert changeset_image.id == image.id
      source_changeset = Enum.find(get_change(changeset, :sources), &(not &1.valid?))
      assert %Ecto.Changeset{} = source_changeset
      assert "has invalid format" in errors_on(source_changeset).source
      assert source_urls(image) == ["https://example.com/existing"]
      assert source_change_count(image) == 0
    end

    test "an unknown well-formed id is not found for a regular actor" do
      # The image loads as nil and a regular actor fails :edit_metadata on the nil
      # Missing image locators resolve to not-found before authorization.
      assert Images.update_image_sources(
               actor(confirmed_user_fixture()),
               "2147483647",
               add_source_attrs("https://x.test")
             ) == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.update_image_sources(
               actor(admin_user_fixture()),
               "2147483647",
               add_source_attrs("https://x.test")
             ) == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.update_image_sources(
               actor(confirmed_user_fixture()),
               "not-a-number",
               add_source_attrs("https://x.test")
             ) == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.update_image_sources(
               actor(confirmed_user_fixture()),
               "99999999999999999999",
               add_source_attrs("https://x.test")
             ) == {:error, :not_found}
    end

    test "an over-limit actor is rate limited and records no source change" do
      # The :source_update counter is primed past the limit, so the rate check
      # (after write-access, before the id parse and load) refuses the write.
      image = image_with_unique_tag_fixture()
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :source_update)

      assert Images.update_image_sources(
               actor,
               to_string(image.id),
               add_source_attrs("https://x.test")
             ) == {:error, :rate_limited}

      assert source_change_count(image) == 0
    end

    test "a successful update records the counter" do
      image = image_with_unique_tag_fixture()
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :source_update)

      assert {:ok, _result} =
               Images.update_image_sources(
                 actor,
                 to_string(image.id),
                 add_source_attrs("https://x.test")
               )

      assert rate_limit_count(actor, :source_update) == "1"
    end

    test "a non-castable id does not consume the rate limit" do
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :source_update)

      assert Images.update_image_sources(
               actor,
               "not-a-number",
               add_source_attrs("https://x.test")
             ) ==
               {:error, :not_found}
    end
  end

  describe "create_image_source_change_squash/2" do
    test "removes only canceled URLs from a batch and deletes empty batches" do
      kept = "https://example.com/kept"
      canceled = "https://example.com/canceled"
      image = image_with_unique_tag_fixture(sources: [kept])
      first = source_change_fixture(image, sources: [{kept, true}, {canceled, true}])
      second = source_change_fixture(image, source_url: canceled, added: false)

      assert {:ok, _} =
               Images.create_image_source_change_squash(actor(moderator_user_fixture()), image.id)

      assert [%{source_url: ^kept, added: true}] = Repo.all(assoc(first, :source_change_sources))
      assert Repo.get(SourceChange, first.id)
      refute Repo.get(SourceChange, second.id)
      assert source_urls(image) == [kept]
    end

    test "cancels a removal and revert, preserving the original source change and other images" do
      image = image_with_unique_tag_fixture()
      other = image_with_unique_tag_fixture()
      contributor = user_fixture()
      first = source_change_fixture(image, %{user_id: contributor.id}) |> Repo.reload!()
      removed = source_change_fixture(image, %{added: false})
      reverted = source_change_fixture(image)
      unrelated = source_change_fixture(other, %{added: false})
      moderator = actor(moderator_user_fixture())

      assert {:ok, _} = Images.create_image_source_change_squash(moderator, image.id)
      assert Repo.get!(SourceChange, first.id) == first
      refute Repo.get(SourceChange, removed.id)
      refute Repo.get(SourceChange, reverted.id)
      assert Repo.get(SourceChange, unrelated.id)
      assert {:ok, _} = Images.create_image_source_change_squash(moderator, image.id)
    end
  end
end
