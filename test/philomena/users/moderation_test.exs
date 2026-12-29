defmodule Philomena.Users.ModerationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.ArtistLinksFixtures
  import Philomena.BadgesFixtures
  import Philomena.CommissionsFixtures
  import Philomena.TagsFixtures
  import Philomena.UserIpsFixtures
  import Philomena.UserFingerprintsFixtures
  import Philomena.FiltersFixtures

  alias Philomena.Users
  alias Philomena.ModerationLogs.Paths
  alias Philomena.Users.User

  # The staff child-write functions share write-access checks and safe target
  # loading, then authorize their action against the real user. This matrix pins
  # the common boundary once; each action below pins its effect, log, and missing
  # target behavior.
  describe "staff user-management authorization gate" do
    test "a missing target is not-found before instance authorization" do
      assert Users.create_user_unlock(actor(), "no-such-user") == {:error, :not_found}
    end

    test "a regular user is rejected" do
      target = managed_target()

      assert Users.create_user_unlock(actor(confirmed_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.create_user_unlock(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "a User-admin role_map moderator is rejected" do
      target = managed_target()

      assert Users.create_user_unlock(actor(user_admin_moderator()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin is permitted" do
      target = managed_target()

      assert {:ok, _user} = Users.create_user_unlock(actor(admin_user_fixture()), target.slug)
    end
  end

  describe "create_user_activation/2" do
    test "an admin reactivates a deactivated user and logs it" do
      target = deactivated_user_fixture()

      assert {:ok, user} = Users.create_user_activation(actor(admin_user_fixture()), target.slug)
      refute user.deleted_at
      refute Users.fetch_user_for_worker!(target.id).deleted_at

      log = last_moderation_log()
      assert log.type == "Admin.User.Activation:create"
      assert log.body == "Reactivated #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = deactivated_user_fixture()

      assert Users.create_user_activation(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.create_user_activation(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_activation/2" do
    test "an admin deactivates a user, recording the actor, and logs it" do
      target = managed_target()
      admin = admin_user_fixture()

      assert {:ok, user} = Users.delete_user_activation(actor(admin), target.slug)
      assert user.deleted_at
      assert user.deleted_by_user_id == admin.id
      assert Users.fetch_user_for_worker!(target.id).deleted_at

      log = last_moderation_log()
      assert log.type == "Admin.User.Activation:delete"
      assert log.body == "Deactivated #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "revokes a reactivation token issued while the account was active" do
      target = managed_target()

      token =
        extract_user_token(fn url ->
          Users.deliver_user_reactivation_instructions(target, url)
        end)

      assert {:ok, _user} = Users.delete_user_activation(actor(admin_user_fixture()), target.slug)
      assert Users.create_reactivation(token) == :error
      assert Users.fetch_user_for_worker!(target.id).deleted_at
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.delete_user_activation(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_activation(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_api_key/2" do
    test "an admin resets the API token and logs it" do
      target = managed_target()
      old_token = target.authentication_token

      assert {:ok, user} = Users.delete_user_api_key(actor(admin_user_fixture()), target.slug)
      assert user.authentication_token != old_token

      assert Users.fetch_user_for_worker!(target.id).authentication_token ==
               user.authentication_token

      log = last_moderation_log()
      assert log.type == "Admin.User.ApiKey:delete"
      assert log.body == "Reset API key for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.delete_user_api_key(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_api_key(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_avatar/2" do
    test "an admin removes the avatar and logs it" do
      target =
        user_with_avatar_fixture(%{name: "avatar_target_#{System.unique_integer([:positive])}"})

      assert {:ok, user} = Users.delete_user_avatar(actor(admin_user_fixture()), target.slug)
      refute user.avatar
      refute Users.fetch_user_for_worker!(target.id).avatar

      log = last_moderation_log()
      assert log.type == "Admin.User.Avatar:delete"
      assert log.body == "Removed avatar for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = user_with_avatar_fixture()

      assert Users.delete_user_avatar(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_avatar(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_downvotes/2" do
    test "an admin starts the downvote wipe and logs it" do
      target = managed_target()

      assert {:ok, user} = Users.delete_user_downvotes(actor(admin_user_fixture()), target.slug)
      assert user.id == target.id

      log = last_moderation_log()
      assert log.type == "Admin.User.Downvote:delete"
      assert log.body == "Wiped downvotes for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.delete_user_downvotes(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_downvotes(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_votes/2" do
    test "an admin starts the vote and fave wipe and logs it" do
      target = managed_target()

      assert {:ok, user} = Users.delete_user_votes(actor(admin_user_fixture()), target.slug)
      assert user.id == target.id

      log = last_moderation_log()
      assert log.type == "Admin.User.Vote:delete"
      assert log.body == "Wiped votes and faves for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.delete_user_votes(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_votes(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "create_user_wipe/3" do
    test "wipes the account and logs the queued PII wipe" do
      target = managed_target()
      link = artist_link_fixture(target, artist_tag_fixture())

      assert {:ok, user} =
               Users.create_user_wipe(actor(admin_user_fixture()), target.slug, :account_and_pii)

      assert user.id == target.id
      assert user.deleted_at
      assert user.slug == Philomena.Slug.slug(user.name)
      refute user.name == target.name
      refute user.email == target.email
      assert %{public: false, aasm_state: "unverified"} = Repo.reload!(link)

      log = last_moderation_log()
      assert log.type == "Admin.User.Wipe:create"
      assert log.body == "Wiped account of #{target.name} and queued PII wipe"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "an account-only wipe keeps artist links private without affecting other users" do
      target = managed_target()
      tag = artist_tag_fixture()
      verified = verified_artist_link_fixture(target, tag)
      private = artist_link_fixture(target, tag, %{"public" => false})
      other = verified_artist_link_fixture(confirmed_user_fixture(), tag)

      assert {:ok, user} =
               Users.create_user_wipe(actor(admin_user_fixture()), target.slug, :account)

      saved = Repo.reload!(verified)
      assert saved.user_id == target.id
      assert saved.tag_id == tag.id
      assert saved.uri == verified.uri
      assert saved.aasm_state == "verified"
      refute saved.public
      refute Repo.reload!(private).public
      assert Repo.reload!(other).public
      assert Repo.preload(user, :public_links).public_links == []
    end

    test "an account-only wipe clears the public profile and retains attribution" do
      admin = admin_user_fixture()
      target = user_with_avatar_fixture()
      ip = user_ip_fixture(target)
      fingerprint = user_fingerprint_fixture(target)
      commission = commission_fixture(target)

      assert {:ok, _} =
               Users.update_profile_description(actor(target), target.slug, %{
                 description: "About me",
                 personal_title: "Artist"
               })

      assert {:ok, user} = Users.create_user_wipe(actor(admin), target.slug, :account)
      wiped = Repo.reload!(target)
      assert wiped.id == user.id
      assert wiped.deleted_at
      assert wiped.deleted_by_user_id == admin.id
      assert wiped.name =~ ~r/^deactivated_/
      assert wiped.slug == Philomena.Slug.slug(wiped.name)
      assert wiped.email != target.email
      refute wiped.avatar
      refute wiped.description
      refute wiped.personal_title
      refute Repo.reload(commission)
      assert Repo.reload!(ip).ip == ip.ip
      assert Repo.reload!(fingerprint).fingerprint == fingerprint.fingerprint

      log = last_moderation_log()
      assert log.type == "Admin.User.Wipe:create"
      assert log.body == "Wiped account of #{target.name}"
      assert log.subject_path == Paths.profile_path(wiped)
    end

    test "removes awards, commission, and items" do
      target = managed_target()
      other = confirmed_user_fixture()
      badge = badge_fixture()
      received = badge_award_fixture(other, target, badge)
      given = badge_award_fixture(target, other, badge)
      commission = commission_fixture(target)
      item = commission_item_fixture(commission)
      other_commission = commission_fixture(other)

      assert {:ok, _user} =
               Users.create_user_wipe(actor(admin_user_fixture()), target.slug, :account)

      refute Repo.reload(received)
      refute Repo.reload(commission)
      refute Repo.reload(item)
      assert Repo.reload(given)
      assert Repo.reload(badge)
      assert Repo.reload(other_commission)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.create_user_wipe(actor(moderator_user_fixture()), target.slug, :account) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.create_user_wipe(actor(admin_user_fixture()), "no-such-user", :account_and_pii) ==
               {:error, :not_found}
    end
  end

  describe "create_user_unlock/2" do
    test "an admin unlocks a locked user and logs it" do
      target = locked_user_fixture(%{name: "unlock_target_#{System.unique_integer([:positive])}"})

      assert {:ok, user} = Users.create_user_unlock(actor(admin_user_fixture()), target.slug)
      refute user.locked_at
      refute Users.fetch_user_for_worker!(target.id).locked_at

      log = last_moderation_log()
      assert log.type == "Admin.User.Unlock:create"
      assert log.body == "Unlocked #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = locked_user_fixture()

      assert Users.create_user_unlock(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.create_user_unlock(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "create_user_verification/2" do
    test "an admin grants verification and logs it" do
      target = managed_target()

      assert {:ok, user} =
               Users.create_user_verification(actor(admin_user_fixture()), target.slug)

      assert user.verified
      assert Users.fetch_user_for_worker!(target.id).verified

      log = last_moderation_log()
      assert log.type == "Admin.User.Verification:create"
      assert log.body == "Granted verification to #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.create_user_verification(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.create_user_verification(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "delete_user_verification/2" do
    test "an admin revokes verification and logs it" do
      target =
        verified_user_fixture(%{name: "unverify_target_#{System.unique_integer([:positive])}"})

      assert {:ok, user} =
               Users.delete_user_verification(actor(admin_user_fixture()), target.slug)

      refute user.verified
      refute Users.fetch_user_for_worker!(target.id).verified

      log = last_moderation_log()
      assert log.type == "Admin.User.Verification:delete"
      assert log.body == "Revoked verification from #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = verified_user_fixture()

      assert Users.delete_user_verification(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_verification(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "new_user_force_filter/2" do
    test "an admin loads the target user" do
      target = managed_target()

      assert {:ok, %Ecto.Changeset{data: user}} =
               Users.new_user_force_filter(actor(admin_user_fixture()), target.slug)

      assert user.id == target.id
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.new_user_force_filter(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.new_user_force_filter(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "create_user_force_filter/3" do
    test "an admin forces a filter and logs it" do
      target = managed_target()
      filter = filter_fixture(confirmed_user_fixture())

      assert {:ok, user} =
               Users.create_user_force_filter(actor(admin_user_fixture()), target.slug, %{
                 "forced_filter_id" => filter.id
               })

      assert user.forced_filter_id == filter.id
      assert Users.fetch_user_for_worker!(target.id).forced_filter_id == filter.id

      log = last_moderation_log()
      assert log.type == "Admin.User.ForceFilter:create"
      assert log.body == "Forced filter #{filter.id} for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a nonexistent forced_filter_id returns the typed form error" do
      target = managed_target()

      assert {:error, %Ecto.Changeset{data: user} = changeset} =
               Users.create_user_force_filter(actor(admin_user_fixture()), target.slug, %{
                 "forced_filter_id" => 2_000_000_000
               })

      assert user.id == target.id
      assert %{forced_filter_id: ["does not exist"]} = errors_on(changeset)
      refute Users.fetch_user_for_worker!(target.id).forced_filter_id
    end

    test "a plain moderator is rejected before the filter is applied" do
      target = managed_target()
      filter = filter_fixture(confirmed_user_fixture())

      assert Users.create_user_force_filter(actor(moderator_user_fixture()), target.slug, %{
               "forced_filter_id" => filter.id
             }) == {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.create_user_force_filter(actor(admin_user_fixture()), "no-such-user", %{}) ==
               {:error, :not_found}
    end
  end

  describe "delete_user_force_filter/2" do
    test "an admin clears a forced filter and logs it" do
      target = managed_target()
      filter = filter_fixture(confirmed_user_fixture())

      target
      |> User.force_filter_changeset(%{"forced_filter_id" => filter.id})
      |> Repo.update!()

      assert {:ok, user} =
               Users.delete_user_force_filter(actor(admin_user_fixture()), target.slug)

      refute user.forced_filter_id
      refute Users.fetch_user_for_worker!(target.id).forced_filter_id

      log = last_moderation_log()
      assert log.type == "Admin.User.ForceFilter:delete"
      assert log.body == "Removed forced filter for #{target.name}"
      assert log.subject_path == Paths.profile_path(user)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.delete_user_force_filter(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.delete_user_force_filter(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "new_user_erase/2" do
    test "an admin loads an ordinary unverified user with roles preloaded" do
      target = managed_target()

      assert {:ok, user} = Users.new_user_erase(actor(admin_user_fixture()), target.slug)
      assert user.id == target.id
      assert is_list(user.roles)
    end

    test "a missing target is not-found before instance authorization" do
      assert Users.new_user_erase(actor(moderator_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end

    test "an unknown slug is not-found" do
      assert Users.new_user_erase(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end

    test "a privileged target is rejected" do
      target = assistant_user_fixture()

      assert {:error, {:privileged, user}} =
               Users.new_user_erase(actor(admin_user_fixture()), target.slug)

      assert user.id == target.id
    end

    test "a verified target is rejected" do
      target = verified_user_fixture()

      assert {:error, {:verified, user}} =
               Users.new_user_erase(actor(admin_user_fixture()), target.slug)

      assert user.id == target.id
    end
  end

  describe "create_user_erase/2" do
    test "an admin erases the user, renaming and deactivating the account, and logs it" do
      target = managed_target()
      original_name = target.name
      link = verified_artist_link_fixture(target, artist_tag_fixture())

      assert {:ok, erased} = Users.create_user_erase(actor(admin_user_fixture()), target.slug)
      assert erased.name =~ ~r/^deactivated_/
      assert erased.name != original_name
      assert erased.deleted_at

      reloaded = Users.fetch_user_for_worker!(target.id)
      assert reloaded.name == erased.name
      assert reloaded.deleted_at
      assert %{public: false, aasm_state: "verified"} = Repo.reload!(link)

      # The log body names the original account; the subject path points at the
      # renamed account.
      log = last_moderation_log()
      assert log.type == "Admin.User.Erase:create"
      assert log.body == "Erased #{original_name}"
      assert log.subject_path == Paths.profile_path(erased)
    end

    test "erasing a self-deactivated account revokes its reactivation token" do
      target = managed_target()

      {:ok, _user} =
        Users.delete_deactivation(actor(target), fn token ->
          send(self(), {:reactivation_token, token})
          "url"
        end)

      assert_received {:reactivation_token, token}

      assert {:ok, erased} = Users.create_user_erase(actor(admin_user_fixture()), target.slug)
      assert erased.deleted_by_user_id == target.id
      assert Users.create_reactivation(token) == :error
      assert Users.fetch_user_for_worker!(target.id).deleted_at
    end

    test "removes awards, commission, and items" do
      target = managed_target()
      other = confirmed_user_fixture()
      badge = badge_fixture()
      received = badge_award_fixture(other, target, badge)
      given = badge_award_fixture(target, other, badge)
      commission = commission_fixture(target)
      item = commission_item_fixture(commission)
      other_commission = commission_fixture(other)

      assert {:ok, _user} = Users.create_user_erase(actor(admin_user_fixture()), target.slug)

      refute Repo.reload(received)
      refute Repo.reload(commission)
      refute Repo.reload(item)
      assert Repo.reload(given)
      assert Repo.reload(badge)
      assert Repo.reload(other_commission)
    end

    test "an unauthorized actor is rejected" do
      target = managed_target()

      assert Users.create_user_erase(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found" do
      assert Users.create_user_erase(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end

    test "a privileged target is rejected without erasing" do
      target = assistant_user_fixture()

      assert {:error, {:privileged, _user}} =
               Users.create_user_erase(actor(admin_user_fixture()), target.slug)

      assert Users.fetch_user_for_worker!(target.id).role == "assistant"
    end

    test "a verified target is rejected without erasing" do
      target = verified_user_fixture()

      assert {:error, {:verified, _user}} =
               Users.create_user_erase(actor(admin_user_fixture()), target.slug)

      refute Users.fetch_user_for_worker!(target.id).deleted_at
    end
  end

  defp artist_tag_fixture, do: tag_fixture(name: "artist:#{unique_tag_name()}")
end
