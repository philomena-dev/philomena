defmodule Philomena.Images.InteractionsTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.ImageHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Multi
  alias Philomena.ImageFaves
  alias Philomena.ImageFaves.ImageFave
  alias Philomena.ImageHides
  alias Philomena.ImageHides.ImageHide
  alias Philomena.Images
  alias Philomena.ImageVotes
  alias Philomena.ImageVotes.ImageVote

  @ban actor_ban()

  defp fave!(image, user) do
    {:ok, _} =
      Multi.new()
      |> ImageFaves.put_fave_for_loaded_image(image, user)
      |> Multi.transact()
  end

  defp vote!(image, user, up) do
    {:ok, _} =
      Multi.new()
      |> ImageVotes.put_vote_for_loaded_image(image, user, up)
      |> Multi.transact()
  end

  defp hide!(image, user) do
    {:ok, _} =
      Multi.new()
      |> ImageHides.put_hide_for_loaded_image(image, user)
      |> Multi.transact()
  end

  defp has_vote?(image, user) do
    Repo.exists?(from v in ImageVote, where: v.image_id == ^image.id and v.user_id == ^user.id)
  end

  defp image_hide_count(image, user) do
    Repo.aggregate(
      from(h in ImageHide, where: h.image_id == ^image.id and h.user_id == ^user.id),
      :count
    )
  end

  defp fave_count(image, user) do
    Repo.aggregate(
      from(f in ImageFave, where: f.image_id == ^image.id and f.user_id == ^user.id),
      :count
    )
  end

  defp vote_row(image, user) do
    Repo.get_by(ImageVote, image_id: image.id, user_id: user.id)
  end

  describe "list_image_faves/2" do
    test "an anonymous actor gets the faves without vote data on a visible image" do
      image = image_with_unique_tag_fixture()

      assert {:ok, {loaded, has_votes}} = Images.list_image_faves(actor(), to_string(image.id))
      assert loaded.id == image.id
      refute has_votes

      # Faves are always preloaded; the tamper-only vote associations are not.
      assert Ecto.assoc_loaded?(loaded.faves)
      refute Ecto.assoc_loaded?(loaded.upvotes)
      refute Ecto.assoc_loaded?(loaded.downvotes)
      refute Ecto.assoc_loaded?(loaded.hides)
    end

    test "a regular user gets the faves without vote data on a visible image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, {loaded, has_votes}} =
               Images.list_image_faves(actor(user), to_string(image.id))

      assert loaded.id == image.id
      refute has_votes

      assert Ecto.assoc_loaded?(loaded.faves)
      refute Ecto.assoc_loaded?(loaded.upvotes)
      refute Ecto.assoc_loaded?(loaded.downvotes)
      refute Ecto.assoc_loaded?(loaded.hides)
    end

    test "faves are preloaded with their user for any actor" do
      faver = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      fave!(image, faver)

      assert {:ok, {loaded, _has_votes}} = Images.list_image_faves(actor(), to_string(image.id))

      [fave] = loaded.faves
      assert fave.user.id == faver.id
    end

    test "a moderator gets has_votes true with the vote associations preloaded" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, {loaded, has_votes}} =
               Images.list_image_faves(actor(moderator), to_string(image.id))

      assert loaded.id == image.id
      assert has_votes

      assert Ecto.assoc_loaded?(loaded.faves)
      assert Ecto.assoc_loaded?(loaded.upvotes)
      assert Ecto.assoc_loaded?(loaded.downvotes)
      assert Ecto.assoc_loaded?(loaded.hides)
    end

    test "an admin gets has_votes true" do
      admin = admin_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, {loaded, has_votes}} =
               Images.list_image_faves(actor(admin), to_string(image.id))

      assert loaded.id == image.id
      assert has_votes
    end

    test "a moderator's vote associations carry their users" do
      moderator = moderator_user_fixture()
      upvoter = confirmed_user_fixture()
      downvoter = confirmed_user_fixture()
      hider = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      vote!(image, upvoter, true)
      vote!(image, downvoter, false)
      hide!(image, hider)

      assert {:ok, {loaded, true}} =
               Images.list_image_faves(actor(moderator), to_string(image.id))

      assert [%{user: %{id: up_id}}] = loaded.upvotes
      assert up_id == upvoter.id
      assert [%{user: %{id: down_id}}] = loaded.downvotes
      assert down_id == downvoter.id
      assert [%{user: %{id: hide_id}}] = loaded.hides
      assert hide_id == hider.id
    end

    test "a hidden image is unauthorized for a regular user" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.list_image_faves(actor(user), to_string(image.id)) == {:error, :unauthorized}
    end

    test "a hidden image is unauthorized for an anonymous actor" do
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert Images.list_image_faves(actor(), to_string(image.id)) == {:error, :unauthorized}
    end

    test "a hidden image is listable by a moderator with has_votes true" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture(hidden_from_users: true)

      assert {:ok, {loaded, true}} =
               Images.list_image_faves(actor(moderator), to_string(image.id))

      assert loaded.id == image.id
    end

    test "accepts an integer id" do
      image = image_with_unique_tag_fixture()

      assert {:ok, {loaded, false}} = Images.list_image_faves(actor(), image.id)
      assert loaded.id == image.id
    end

    test "an unknown well-formed id is not found for an anonymous actor" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.list_image_faves(actor(), "2147483647") == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a regular user" do
      assert Images.list_image_faves(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a moderator" do
      assert Images.list_image_faves(actor(moderator_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.list_image_faves(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.list_image_faves(actor(), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, ahead of any authorization.
      assert Images.list_image_faves(actor(), "99999999999999999999") == {:error, :not_found}
    end
  end

  describe "delete_user_vote/3" do
    test "a moderator removes a target user's upvote, adjusting the score" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      baseline_score = Repo.reload!(image).score

      vote!(image, target, true)
      assert has_vote?(image, target)
      assert Repo.reload!(image).score == baseline_score + 1

      assert {:ok, returned} =
               Images.delete_user_vote(
                 actor(moderator),
                 to_string(image.id),
                 to_string(target.id)
               )

      assert returned.id == image.id
      refute has_vote?(image, target)
      assert Repo.reload!(image).score == baseline_score
    end

    test "removing an upvote writes an exact moderation log" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      vote!(image, target, true)

      assert {:ok, _} =
               Images.delete_user_vote(
                 actor(moderator),
                 to_string(image.id),
                 to_string(target.id)
               )

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Image.Tamper:create"
      assert log.subject_path == "/images/#{image.id}"
      assert log.body == "Deleted upvote by #{target.name} on image #{image.id}"
    end

    test "removing a downvote writes a log naming a downvote" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      vote!(image, target, false)

      assert {:ok, _} =
               Images.delete_user_vote(
                 actor(moderator),
                 to_string(image.id),
                 to_string(target.id)
               )

      refute has_vote?(image, target)

      log = only_moderation_log!()
      assert log.body == "Deleted downvote by #{target.name} on image #{image.id}"
    end

    test "removing a vote the user never cast still succeeds, logging a plain vote" do
      # With no upvote or downvote deleted, the type derivation falls through to
      # the neutral "vote".
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      refute has_vote?(image, target)

      assert {:ok, returned} =
               Images.delete_user_vote(
                 actor(moderator),
                 to_string(image.id),
                 to_string(target.id)
               )

      assert returned.id == image.id

      log = only_moderation_log!()
      assert log.body == "Deleted vote by #{target.name} on image #{image.id}"
    end

    test "accepts bare integer ids" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      vote!(image, target, true)

      assert {:ok, returned} = Images.delete_user_vote(actor(moderator), image.id, target.id)
      assert returned.id == image.id
      refute has_vote?(image, target)
    end

    test "a regular user is unauthorized and the vote is left intact" do
      # Image :tamper authorization runs before the user load, so a regular user
      # is denied without the vote being touched.
      user = confirmed_user_fixture()
      target = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      vote!(image, target, true)

      assert Images.delete_user_vote(actor(user), to_string(image.id), to_string(target.id)) ==
               {:error, :unauthorized}

      assert has_vote?(image, target)
      assert moderation_log_count() == 0
    end

    test "a regular user with a garbage user_id is still unauthorized" do
      # The :tamper check precedes the user load, so a non-castable user id never
      # reaches the not-found path for an unprivileged actor.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.delete_user_vote(actor(user), to_string(image.id), "not-a-number") ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "an anonymous actor with a garbage user_id is unauthorized" do
      image = image_with_unique_tag_fixture()

      assert Images.delete_user_vote(actor(), to_string(image.id), "not-a-number") ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown user_id is not found and writes no log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.delete_user_vote(actor(moderator), to_string(image.id), "2147483647") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a moderator with a non-castable user_id is not found and writes no log" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert Images.delete_user_vote(actor(moderator), to_string(image.id), "not-a-number") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an unknown well-formed image_id is not found for a non-admin actor" do
      # Missing image locators resolve to not-found before authorization.
      user = confirmed_user_fixture()
      target = confirmed_user_fixture()

      assert Images.delete_user_vote(actor(user), "2147483647", to_string(target.id)) ==
               {:error, :not_found}
    end

    test "an unknown well-formed image_id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()
      target = confirmed_user_fixture()

      assert Images.delete_user_vote(actor(admin), "2147483647", to_string(target.id)) ==
               {:error, :not_found}
    end

    test "a non-castable image_id is not found" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()

      assert Images.delete_user_vote(actor(moderator), "not-a-number", to_string(target.id)) ==
               {:error, :not_found}
    end
  end

  describe "create_image_user_hide/2" do
    test "a signed-in actor hides a visible image, recording a row and bumping the count" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      baseline = Repo.reload!(image).hides_count

      assert {:ok, hidden} = Images.create_image_user_hide(actor(user), to_string(image.id))
      assert hidden.id == image.id
      assert hidden.hides_count == baseline + 1
      assert image_hide_count(image, user) == 1
    end

    test "hiding again when already hidden leaves a single row" do
      # create appends a delete before the insert, so a repeat replaces the row
      # rather than stacking, and the count nets out unchanged.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      baseline = Repo.reload!(image).hides_count

      assert {:ok, _} = Images.create_image_user_hide(actor(user), to_string(image.id))
      assert {:ok, again} = Images.create_image_user_hide(actor(user), to_string(image.id))

      assert again.hides_count == baseline + 1
      assert image_hide_count(image, user) == 1
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, hidden} = Images.create_image_user_hide(actor(user), image.id)
      assert hidden.id == image.id
      assert image_hide_count(image, user) == 1
    end

    test "a banned actor is rejected before any loading, even with a garbage id" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.create_image_user_hide(actor, "not-a-number") == {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.create_image_user_hide(actor, "not-a-number") == {:error, :unauthorized}
    end

    test "a non-castable id is not found" do
      assert Images.create_image_user_hide(actor(confirmed_user_fixture()), "not-a-number") ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.create_image_user_hide(
               actor(confirmed_user_fixture()),
               "99999999999999999999"
             ) ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a regular actor" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.create_image_user_hide(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a moderator" do
      assert Images.create_image_user_hide(actor(moderator_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.create_image_user_hide(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end
  end

  describe "delete_image_user_hide/2" do
    test "a signed-in actor unhides an image, removing the row and decrementing" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      baseline = Repo.reload!(image).hides_count
      {:ok, _} = Images.create_image_user_hide(actor(user), to_string(image.id))
      assert image_hide_count(image, user) == 1

      assert {:ok, unhidden} = Images.delete_image_user_hide(actor(user), to_string(image.id))
      assert unhidden.id == image.id
      assert unhidden.hides_count == baseline
      assert image_hide_count(image, user) == 0
    end

    test "unhiding when no row exists still succeeds" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      baseline = Repo.reload!(image).hides_count
      assert image_hide_count(image, user) == 0

      assert {:ok, unhidden} = Images.delete_image_user_hide(actor(user), to_string(image.id))
      assert unhidden.id == image.id
      assert unhidden.hides_count == baseline
      assert image_hide_count(image, user) == 0
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      {:ok, _} = Images.create_image_user_hide(actor(user), image.id)

      assert {:ok, unhidden} = Images.delete_image_user_hide(actor(user), image.id)
      assert unhidden.id == image.id
      assert image_hide_count(image, user) == 0
    end

    test "a banned actor is rejected before any loading, even with a garbage id" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Images.delete_image_user_hide(actor, "not-a-number") == {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Images.delete_image_user_hide(actor, "not-a-number") == {:error, :unauthorized}
    end

    test "a non-castable id is not found" do
      assert Images.delete_image_user_hide(actor(confirmed_user_fixture()), "not-a-number") ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.delete_image_user_hide(
               actor(confirmed_user_fixture()),
               "99999999999999999999"
             ) ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a regular actor" do
      assert Images.delete_image_user_hide(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      assert Images.delete_image_user_hide(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end
  end

  describe "image interaction prerequisites" do
    test "normalizes write-access and image-loading failures in the owning actions" do
      assert Images.create_image_fave(
               actor(confirmed_user_fixture(), ban: @ban),
               "not-a-number"
             ) == {:error, :ban}

      assert Images.create_image_fave(
               actor(confirmed_user_fixture(), fingerprint: nil),
               "not-a-number"
             ) == {:error, :unauthorized}

      assert Images.create_image_fave(actor(confirmed_user_fixture()), "not-a-number") ==
               {:error, :not_found}

      assert Images.create_image_fave(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}

      assert Images.create_image_fave(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "the Images-owned service enforces complex forced filters" do
      image = image_with_unique_tag_fixture()
      other_image = image_with_unique_tag_fixture()

      {user, _filter} =
        force_filter(confirmed_user_fixture(), hidden_complex_str: "id:#{image.id}")

      assert Images.verify_forced_filter_access(actor(user), image) ==
               {:error, :forced_filter}

      assert Images.verify_forced_filter_access(actor(user), other_image) == :ok
    end

    test "fave and vote creates and deletes all enforce forced hidden tags" do
      image = image_fixture(tags: "safe")
      [tag] = image.tags
      user = confirmed_user_fixture()

      fave!(image, user)
      vote!(image, user, true)
      {user, _filter} = force_filter(user, hidden_tag_ids: [tag.id])
      actor = actor(user)

      assert Images.create_image_fave(actor, image.id) == {:error, :forced_filter}
      assert Images.delete_image_fave(actor, image.id) == {:error, :forced_filter}
      assert Images.create_image_vote(actor, image.id, %{up: false}) == {:error, :forced_filter}
      assert Images.delete_image_vote(actor, image.id) == {:error, :forced_filter}

      assert fave_count(image, user) == 1
      assert %ImageVote{up: true} = vote_row(image, user)
    end
  end

  describe "create_image_fave/2" do
    test "records a fave and an implicit upvote, bumping faves_count and score" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      base_faves = Repo.reload!(image).faves_count

      assert {:ok, faved} = Images.create_image_fave(actor(user), image.id)
      assert faved.id == image.id
      assert faved.faves_count == base_faves + 1
      assert faved.score == base_score + 1

      assert fave_count(image, user) == 1
      assert %ImageVote{up: true} = vote_row(image, user)
    end

    test "replaces an existing downvote with the fave's upvote" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score

      vote!(image, user, false)
      assert %ImageVote{up: false} = vote_row(image, user)

      assert {:ok, faved} = Images.create_image_fave(actor(user), image.id)
      assert %ImageVote{up: true} = vote_row(image, user)
      assert faved.score == base_score + 1
    end

    test "faving again when already faved stays at a single fave row" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_faves = Repo.reload!(image).faves_count

      assert {:ok, _} = Images.create_image_fave(actor(user), image.id)
      assert {:ok, again} = Images.create_image_fave(actor(user), image.id)

      assert fave_count(image, user) == 1
      assert again.faves_count == base_faves + 1
    end
  end

  describe "delete_image_fave/2" do
    test "removes the fave but keeps the upvote, dropping faves_count and leaving score" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      base_faves = Repo.reload!(image).faves_count

      {:ok, faved} = Images.create_image_fave(actor(user), image.id)
      assert fave_count(image, user) == 1

      assert {:ok, unfaved} = Images.delete_image_fave(actor(user), image.id)
      assert unfaved.id == image.id
      assert fave_count(image, user) == 0
      assert unfaved.faves_count == base_faves
      # The implicit upvote survives, so the score stays where the fave put it.
      assert unfaved.score == base_score + 1
      assert %ImageVote{up: true} = vote_row(image, user)
      assert faved.score == unfaved.score
    end

    test "unfaving when no fave exists still succeeds" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_faves = Repo.reload!(image).faves_count
      assert fave_count(image, user) == 0

      assert {:ok, unfaved} = Images.delete_image_fave(actor(user), image.id)
      assert unfaved.id == image.id
      assert fave_count(image, user) == 0
      assert unfaved.faves_count == base_faves
    end
  end

  describe "create_image_vote/3" do
    test "an upvote records the row and bumps score and upvotes_count" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      base_upvotes = Repo.reload!(image).upvotes_count

      assert {:ok, voted} = Images.create_image_vote(actor(user), image.id, %{up: true})
      assert voted.id == image.id
      assert voted.score == base_score + 1
      assert voted.upvotes_count == base_upvotes + 1
      assert %ImageVote{up: true} = vote_row(image, user)
    end

    test "a downvote records the row and drops score" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      base_downvotes = Repo.reload!(image).downvotes_count

      assert {:ok, voted} = Images.create_image_vote(actor(user), image.id, %{up: false})
      assert voted.score == base_score - 1
      assert voted.downvotes_count == base_downvotes + 1
      assert %ImageVote{up: false} = vote_row(image, user)
    end

    test "revoting flips an existing downvote to an upvote in a single row" do
      # From the downvoted state the score swings up by two (the downvote is
      # removed and an upvote added), ending one above the baseline.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score

      vote!(image, user, false)
      assert %ImageVote{up: false} = vote_row(image, user)
      assert Repo.reload!(image).score == base_score - 1

      assert {:ok, voted} = Images.create_image_vote(actor(user), image.id, %{up: true})
      # get_by raises on more than one row, so a returned struct confirms a
      # single vote row survived the flip.
      assert %ImageVote{up: true} = vote_row(image, user)
      assert voted.score == base_score + 1
    end
  end

  describe "delete_image_vote/2" do
    test "removing an upvote restores the score" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      {:ok, _} = Images.create_image_vote(actor(user), image.id, %{up: true})

      assert {:ok, unvoted} = Images.delete_image_vote(actor(user), image.id)
      assert unvoted.id == image.id
      assert vote_row(image, user) == nil
      assert unvoted.score == base_score
    end

    test "removing a downvote restores the score" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      vote!(image, user, false)

      assert {:ok, unvoted} = Images.delete_image_vote(actor(user), image.id)
      assert vote_row(image, user) == nil
      assert unvoted.score == base_score
    end

    test "unvoting when no vote exists still succeeds" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      base_score = Repo.reload!(image).score
      refute has_vote?(image, user)

      assert {:ok, unvoted} = Images.delete_image_vote(actor(user), image.id)
      assert unvoted.id == image.id
      assert unvoted.score == base_score
      refute has_vote?(image, user)
    end
  end
end
