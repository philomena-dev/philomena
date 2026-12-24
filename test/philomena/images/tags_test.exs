defmodule Philomena.Images.TagsTest do
  use Philomena.DataCase, async: true

  import Philomena.ImageHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.TagChanges.Limits
  alias Philomena.TagChanges.TagChange
  alias Philomena.Images.Image
  alias Philomena.Tags.Tag

  @ban actor_ban()

  defp tag_names(image) do
    image
    |> Repo.preload(:tags, force: true)
    |> Map.fetch!(:tags)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  describe "update_image_tags/3" do
    setup do
      # The shared attribution fixture's anonymous identity (i:<ip>) is not rolled
      # back by the SQL sandbox and accumulates across runs, so clear it before
      # each test. Signed-in tests use fresh users, whose u:<id> bucket starts
      # empty on its own.
      reset_tag_change_limits()
      :ok
    end

    # Use a separate rating during bulk inserts so tests creating "safe" images can proceed.
    @tag timeout: 120_000
    test "allows exactly 6000 tags on a single image" do
      image = image_fixture(tags: "semi-grimdark")
      names = for n <- 1..5_999, do: "single image bulk tag #{n}"
      tag_input = Enum.join(["semi-grimdark" | names], ", ")

      assert {:ok, _} =
               Images.update_image_tags(
                 actor(admin_user_fixture()),
                 image.id,
                 tag_attrs("semi-grimdark", tag_input)
               )

      assert MapSet.new(image_tag_names(image)) == MapSet.new(["semi-grimdark" | names])
      assert Repo.aggregate(Philomena.TagChanges.TagChangeTag, :count) == 5_999

      assert Repo.aggregate(
               from(t in Tag, where: t.name in ^names and t.images_count == 1),
               :count
             ) ==
               5_999
    end

    test "returns a tag form error above 6000 tags and rolls back new tags" do
      image = image_fixture(tags: "semi-grimdark")
      names = for n <- 1..6_000, do: "over limit tag #{n}"

      assert {:error, changeset} =
               Images.update_image_tags(
                 actor(admin_user_fixture()),
                 image.id,
                 tag_attrs("semi-grimdark", Enum.join(["semi-grimdark" | names], ", "))
               )

      assert "must contain at most 6000 tags" in errors_on(changeset).tag_input
      assert image_tag_names(image) == ["semi-grimdark"]
      assert Repo.aggregate(Tag, :count) == 1
      assert Repo.aggregate(TagChange, :count) == 0
    end

    test "broadcasts tag and rendered image updates after persistence for an approved image" do
      user = confirmed_user_fixture()
      image = image_fixture()
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, _result} =
               Images.update_image_tags(
                 actor(user),
                 image.id,
                 tag_attrs("safe", "safe, broadcast tag, another broadcast tag")
               )

      assert_receive %Events.ImageTagUpdate{
        image_id: ^image_id,
        added_tag_names: added,
        removed_tag_names: []
      }

      assert Enum.sort(added) == ["another broadcast tag", "broadcast tag"]

      assert_receive %Events.ImageUpdate{image: %Image{id: ^image_id, tags: tags}}

      assert Enum.sort(Enum.map(tags, & &1.name)) == [
               "another broadcast tag",
               "broadcast tag",
               "safe"
             ]
    end

    test "does not broadcast tag and rendered image updates after persistence for an unapproved image" do
      user = confirmed_user_fixture()
      image = image_fixture(approved: false)
      :ok = Events.subscribe_events()
      image_id = image.id

      assert {:ok, _result} =
               Images.update_image_tags(
                 actor(user),
                 image.id,
                 tag_attrs("safe", "safe, broadcast tag, another broadcast tag")
               )

      refute_receive %Events.ImageTagUpdate{image_id: ^image_id}

      refute_receive %Events.ImageUpdate{image: %Image{id: ^image_id}}
    end

    test "a signed-in actor changes tags, recording an attributed change and bumping stats" do
      user = confirmed_user_fixture()
      image = image_fixture()

      assert {:ok, result} =
               Images.update_image_tags(
                 actor(user),
                 to_string(image.id),
                 tag_attrs("safe", "safe, added test tag, other added tag")
               )

      assert result.image.id == image.id
      assert Enum.find(result.image.tags, &(&1.name == "added test tag")).images_count == 1
      assert Enum.find(result.image.tags, &(&1.name == "other added tag")).images_count == 1
      assert result.tag_change_count >= 1
      assert result.tag_change_tag_count >= 1

      assert tag_names(image) == ["added test tag", "other added tag", "safe"]

      change = Repo.one(from tc in TagChange, where: tc.image_id == ^image.id)
      assert change.user_id == user.id

      assert Repo.reload!(user).metadata_updates_count == 1
    end

    test "an anonymous fingerprinted actor records a change with no user" do
      image = image_fixture()

      assert {:ok, _result} =
               Images.update_image_tags(
                 actor(nil, ip: random_ip()),
                 to_string(image.id),
                 tag_attrs("safe", "safe, added test tag, other added tag")
               )

      change = Repo.one(from tc in TagChange, where: tc.image_id == ^image.id)
      assert change.user_id == nil
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_fixture()

      assert {:ok, result} =
               Images.update_image_tags(
                 actor(user),
                 image.id,
                 tag_attrs("safe", "safe, added test tag, other added tag")
               )

      assert result.image.id == image.id
    end

    test "a banned actor is rejected before any loading, even with a garbage id" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.update_image_tags(actor, "not-a-number", tag_attrs("safe", "safe, a, b")) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.update_image_tags(actor, "not-a-number", tag_attrs("safe", "safe, a, b")) ==
               {:error, :unauthorized}
    end

    test "an image with tag editing disabled is unauthorized and records no change" do
      user = confirmed_user_fixture()
      image = image_fixture(tag_editing_allowed: false)

      assert Images.update_image_tags(
               actor(user),
               to_string(image.id),
               tag_attrs("safe", "safe, added test tag, other added tag")
             ) == {:error, :unauthorized}

      refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
    end

    test "reducing below the minimum tag count is a changeset error with tags unchanged" do
      user = confirmed_user_fixture()
      image = image_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Images.update_image_tags(
                 actor(user),
                 to_string(image.id),
                 tag_attrs("safe", "safe, one more")
               )

      assert tag_names(image) == ["safe"]
      refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
    end

    test "exceeding the tag-change rate limit rolls the transaction back" do
      user = confirmed_user_fixture()
      image = image_fixture()
      ip = %Postgrex.INET{address: {203, 0, 113, 1}, netmask: 32}

      # Fill the user's tag bucket to the 50-change limit so the next multi-tag
      # update trips check_limits. The counter carries a 10-minute TTL that the
      # SQL sandbox does not roll back, so clear it afterward.
      :ok = Limits.record_action(user, ip, 50, 0)
      on_exit(fn -> reset_tag_change_limits(user: user, ip: ip) end)

      assert Images.update_image_tags(
               actor(user),
               to_string(image.id),
               tag_attrs("safe", "safe, added test tag, other added tag")
             ) == {:error, :rate_limited}

      assert tag_names(image) == ["safe"]
      refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
    end

    test "an unknown well-formed id is not found for a regular actor" do
      # The image loads as nil and a regular actor fails :edit_metadata on the nil
      # Missing image locators resolve to not-found before authorization.
      assert Images.update_image_tags(
               actor(confirmed_user_fixture()),
               "2147483647",
               tag_attrs("safe", "safe, a, b")
             ) == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.update_image_tags(
               actor(admin_user_fixture()),
               "2147483647",
               tag_attrs("safe", "safe, a, b")
             ) == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.update_image_tags(
               actor(confirmed_user_fixture()),
               "not-a-number",
               tag_attrs("safe", "safe, a, b")
             ) == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.update_image_tags(
               actor(confirmed_user_fixture()),
               "99999999999999999999",
               tag_attrs("safe", "safe, a, b")
             ) == {:error, :not_found}
    end

    test "an over-limit once-per-window actor is rate limited and records no change" do
      # This is the new once-per-window counter (rl:tag_update:*), distinct from
      # the tag-count limiter (rltcn:/rltcr:) the test above exercises. Priming it
      # over the limit makes the rate check (after write-access, before the load)
      # refuse the write.
      image = image_fixture()
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :tag_update)

      assert Images.update_image_tags(
               actor,
               to_string(image.id),
               tag_attrs("safe", "safe, added test tag, other added tag")
             ) == {:error, :rate_limited}

      assert tag_names(image) == ["safe"]
      refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
    end

    test "a successful update records the once-per-window counter" do
      image = image_fixture()
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :tag_update)

      assert {:ok, _result} =
               Images.update_image_tags(
                 actor,
                 to_string(image.id),
                 tag_attrs("safe", "safe, added test tag, other added tag")
               )

      assert rate_limit_count(actor, :tag_update) == "1"
    end

    test "a non-castable id does not consume the rate limit" do
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :tag_update)

      assert Images.update_image_tags(actor, "not-a-number", tag_attrs("safe", "safe, a, b")) ==
               {:error, :not_found}
    end
  end
end
