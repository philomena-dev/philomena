defmodule Philomena.Bans.FingerprintTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.BansFixtures
  import Philomena.UsersFixtures

  alias Philomena.Bans

  @pagination %{page_number: 1, page_size: 25}

  describe "list_fingerprint_bans/3" do
    test "a moderator gets the paginated fingerprint bans" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()

      assert {:ok, page, _changeset} =
               Bans.list_fingerprint_bans(actor(moderator), %{}, @pagination)

      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "the bq branch matches a ban by its generated ban id" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()
      _other = fingerprint_ban_fixture()

      assert {:ok, page, _changeset} =
               Bans.list_fingerprint_bans(
                 actor(moderator),
                 %{"bq" => ban.generated_ban_id},
                 @pagination
               )

      assert Enum.map(page.entries, & &1.id) == [ban.id]
    end

    test "the fingerprint branch filters to an exact fingerprint" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture(%{"fingerprint" => "c0ffee1234"})
      _other = fingerprint_ban_fixture(%{"fingerprint" => "deadbeef"})

      assert {:ok, page, _changeset} =
               Bans.list_fingerprint_bans(
                 actor(moderator),
                 %{"fingerprint" => "c0ffee1234"},
                 @pagination
               )

      assert Enum.map(page.entries, & &1.id) == [ban.id]
    end

    test "a regular user is not authorized" do
      assert Bans.list_fingerprint_bans(actor(confirmed_user_fixture()), %{}, @pagination) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.list_fingerprint_bans(actor(), %{}, @pagination) == {:error, :unauthorized}
    end
  end

  describe "new_fingerprint_ban/2" do
    test "a moderator gets a changeset prefilled with the fingerprint" do
      moderator = moderator_user_fixture()

      assert {:ok, %Ecto.Changeset{} = changeset} =
               Bans.new_fingerprint_ban(actor(moderator), "c0ffee1234")

      assert Ecto.Changeset.get_field(changeset, :fingerprint) == "c0ffee1234"
    end

    test "a regular user is not authorized" do
      assert Bans.new_fingerprint_ban(actor(confirmed_user_fixture()), "c0ffee1234") ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.new_fingerprint_ban(actor(), "c0ffee1234") == {:error, :unauthorized}
    end
  end

  describe "create_fingerprint_ban/2" do
    test "a moderator creates a ban and a moderation log is written" do
      moderator = moderator_user_fixture()

      assert {:ok, ban} =
               Bans.create_fingerprint_ban(actor(moderator), valid_fingerprint_ban_attrs())

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Admin.FingerprintBan:create"
      assert log.subject_path == "/admin/fingerprint_bans"
      assert log.body == "Created a fingerprint ban #{ban.generated_ban_id}"
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.create_fingerprint_ban(actor(moderator), %{
                 valid_fingerprint_ban_attrs()
                 | "reason" => ""
               })

      assert moderation_log_count() == 0
    end

    test "a regular user is not authorized" do
      assert Bans.create_fingerprint_ban(
               actor(confirmed_user_fixture()),
               valid_fingerprint_ban_attrs()
             ) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.create_fingerprint_ban(actor(), valid_fingerprint_ban_attrs()) ==
               {:error, :unauthorized}
    end
  end

  describe "edit_fingerprint_ban/2" do
    test "a moderator loads the ban" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()

      assert {:ok, {loaded, %Ecto.Changeset{}}} =
               Bans.edit_fingerprint_ban(actor(moderator), ban.id)

      assert loaded.id == ban.id
    end

    test "an unknown id is not found for a moderator" do
      moderator = moderator_user_fixture()

      assert Bans.edit_fingerprint_ban(actor(moderator), 2_147_483_647) ==
               {:error, :not_found}
    end

    test "an unknown id is not found for an admin" do
      admin = admin_user_fixture()

      assert Bans.edit_fingerprint_ban(actor(admin), 2_147_483_647) ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()
      assert Bans.edit_fingerprint_ban(actor(moderator), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = fingerprint_ban_fixture()

      assert Bans.edit_fingerprint_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end
  end

  describe "update_fingerprint_ban/3" do
    test "a moderator updates the ban and a moderation log is written" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()

      assert {:ok, updated} =
               Bans.update_fingerprint_ban(actor(moderator), ban.id, %{"reason" => "Changed"})

      assert updated.reason == "Changed"

      log = only_moderation_log!()
      assert log.type == "Admin.FingerprintBan:update"
      assert log.subject_path == "/admin/fingerprint_bans"
      assert log.body == "Updated a fingerprint ban #{ban.generated_ban_id}"
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.update_fingerprint_ban(actor(moderator), ban.id, %{"reason" => ""})

      assert moderation_log_count() == 0
    end

    test "an unknown id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.update_fingerprint_ban(actor(moderator), 2_147_483_647, %{"reason" => "x"}) ==
               {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = fingerprint_ban_fixture()

      assert Bans.update_fingerprint_ban(actor(confirmed_user_fixture()), ban.id, %{
               "reason" => "x"
             }) ==
               {:error, :unauthorized}
    end
  end

  describe "delete_fingerprint_ban/2" do
    test "an admin deletes the ban and a moderation log is written" do
      admin = admin_user_fixture()
      ban = fingerprint_ban_fixture()

      assert {:ok, deleted} = Bans.delete_fingerprint_ban(actor(admin), ban.id)
      assert deleted.id == ban.id
      refute Repo.get(Bans.Fingerprint, ban.id)

      log = only_moderation_log!()
      assert log.type == "Admin.FingerprintBan:delete"
      assert log.subject_path == "/admin/fingerprint_bans"
      assert log.body == "Deleted a fingerprint ban #{ban.generated_ban_id}"
    end

    test "a moderator with a real ban id is not authorized to delete" do
      moderator = moderator_user_fixture()
      ban = fingerprint_ban_fixture()

      assert Bans.delete_fingerprint_ban(actor(moderator), ban.id) == {:error, :unauthorized}
      assert Repo.get(Bans.Fingerprint, ban.id)
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown id is not found" do
      moderator = moderator_user_fixture()
      assert Bans.delete_fingerprint_ban(actor(moderator), 2_147_483_647) == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      admin = admin_user_fixture()
      assert Bans.delete_fingerprint_ban(actor(admin), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = fingerprint_ban_fixture()

      assert Bans.delete_fingerprint_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end
  end
end
