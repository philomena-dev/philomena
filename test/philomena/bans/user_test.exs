defmodule Philomena.Bans.UserTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.BansFixtures
  import Philomena.UserIpsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Bans

  @pagination %{page_number: 1, page_size: 25}

  describe "list_user_bans/3" do
    test "a moderator gets the paginated user bans" do
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, page, _changeset} = Bans.list_user_bans(actor(moderator), %{}, @pagination)
      assert %Scrivener.Page{} = page
      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "an admin gets the paginated user bans" do
      admin = admin_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, page, _changeset} = Bans.list_user_bans(actor(admin), %{}, @pagination)
      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "a regular user is not authorized" do
      assert Bans.list_user_bans(actor(confirmed_user_fixture()), %{}, @pagination) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.list_user_bans(actor(), %{}, @pagination) == {:error, :unauthorized}
    end

    test "the bq branch matches a ban by its generated ban id" do
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()
      _other = user_ban_fixture()

      assert {:ok, page, _changeset} =
               Bans.list_user_bans(
                 actor(moderator),
                 %{"bq" => ban.generated_ban_id},
                 @pagination
               )

      assert Enum.map(page.entries, & &1.id) == [ban.id]
    end

    test "the bq branch matches a ban by the banned user's name" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture(%{name: "bantargetname"})
      ban = user_ban_fixture(target)

      assert {:ok, page, _changeset} =
               Bans.list_user_bans(actor(moderator), %{"bq" => "bantargetname"}, @pagination)

      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "the user_id branch filters to that user's bans" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      ban = user_ban_fixture(target)
      _other = user_ban_fixture()

      assert {:ok, page, _changeset} =
               Bans.list_user_bans(actor(moderator), %{"user_id" => "#{target.id}"}, @pagination)

      assert Enum.map(page.entries, & &1.id) == [ban.id]
    end

    test "a non-integer user_id filter returns a changeset error" do
      moderator = moderator_user_fixture()

      assert {:error, changeset} =
               Bans.list_user_bans(actor(moderator), %{"user_id" => "abc"}, @pagination)

      assert {"is invalid", _opts} = changeset.errors[:user_id]
    end
  end

  describe "new_user_ban/2" do
    test "a moderator gets the target and a changeset for a known user id" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()

      assert {:ok, {loaded, %Ecto.Changeset{}}} =
               Bans.new_user_ban(actor(moderator), "#{target.id}")

      assert loaded.id == target.id
    end

    test "an unknown but castable user id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.new_user_ban(actor(moderator), "2147483647") == {:error, :not_found}
    end

    test "a non-castable user id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.new_user_ban(actor(moderator), "abc") == {:error, :not_found}
    end

    test "a nil user id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.new_user_ban(actor(moderator), nil) == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      target = confirmed_user_fixture()

      assert Bans.new_user_ban(actor(confirmed_user_fixture()), "#{target.id}") ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      target = confirmed_user_fixture()
      assert Bans.new_user_ban(actor(), "#{target.id}") == {:error, :unauthorized}
    end
  end

  describe "create_user_ban/2" do
    test "a moderator creates a ban and a moderation log is written" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()

      assert {:ok, ban} =
               Bans.create_user_ban(actor(moderator), target.id, valid_user_ban_attrs())

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Admin.UserBan:create"
      assert log.subject_path == "/admin/user_bans"
      assert log.body == "Created a user ban #{ban.generated_ban_id}"
    end

    test "an admin creates a ban" do
      admin = admin_user_fixture()
      target = confirmed_user_fixture()

      assert {:ok, _ban} = Bans.create_user_ban(actor(admin), target.id, valid_user_ban_attrs())
    end

    test "creation automatically bans the target's latest IPv6 /64" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      user_ip_fixture(target, "2001:db8:1:2:3:4:5:6")

      assert {:ok, _ban} =
               Bans.create_user_ban(actor(moderator), target.id, valid_user_ban_attrs())

      assert %Bans.Subnet{
               specification: %Postgrex.INET{
                 address: {0x2001, 0xDB8, 1, 2, 0, 0, 0, 0},
                 netmask: 64
               }
             } = Repo.one!(Bans.Subnet)
    end

    test "creation automatically bans the target's latest IPv4 address unchanged" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      user_ip_fixture(target, "203.0.113.51")

      assert {:ok, _ban} =
               Bans.create_user_ban(actor(moderator), target.id, valid_user_ban_attrs())

      assert %Bans.Subnet{
               specification: %Postgrex.INET{address: {203, 0, 113, 51}, netmask: 32}
             } = Repo.one!(Bans.Subnet)
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.create_user_ban(actor(moderator), target.id, %{
                 valid_user_ban_attrs()
                 | "reason" => ""
               })

      assert moderation_log_count() == 0
    end

    test "a regular user is not authorized and creates nothing" do
      target = confirmed_user_fixture()

      assert Bans.create_user_ban(
               actor(confirmed_user_fixture()),
               target.id,
               valid_user_ban_attrs()
             ) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "an anonymous visitor is not authorized" do
      target = confirmed_user_fixture()

      assert Bans.create_user_ban(actor(), target.id, valid_user_ban_attrs()) ==
               {:error, :unauthorized}
    end
  end

  describe "edit_user_ban/2" do
    test "a moderator loads the ban with the banned user preloaded" do
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, {loaded, %Ecto.Changeset{}}} =
               Bans.edit_user_ban(actor(moderator), ban.id)

      assert loaded.id == ban.id
      refute match?(%Ecto.Association.NotLoaded{}, loaded.user)
    end

    test "an admin loads the ban" do
      admin = admin_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, {loaded, _}} = Bans.edit_user_ban(actor(admin), ban.id)
      assert loaded.id == ban.id
    end

    test "an unknown id is not found for a moderator" do
      moderator = moderator_user_fixture()
      assert Bans.edit_user_ban(actor(moderator), 2_147_483_647) == {:error, :not_found}
    end

    test "an unknown id is not found for an admin" do
      admin = admin_user_fixture()
      assert Bans.edit_user_ban(actor(admin), 2_147_483_647) == {:error, :not_found}
    end

    test "a non-castable id is not found for a moderator" do
      moderator = moderator_user_fixture()
      assert Bans.edit_user_ban(actor(moderator), "abc") == {:error, :not_found}
    end

    test "a non-castable id is not found for an admin" do
      admin = admin_user_fixture()
      assert Bans.edit_user_ban(actor(admin), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = user_ban_fixture()

      assert Bans.edit_user_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      ban = user_ban_fixture()
      assert Bans.edit_user_ban(actor(), ban.id) == {:error, :unauthorized}
    end
  end

  describe "update_user_ban/3" do
    test "a moderator updates the ban and a moderation log is written" do
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, updated} =
               Bans.update_user_ban(actor(moderator), ban.id, %{"reason" => "Changed"})

      assert updated.reason == "Changed"

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Admin.UserBan:update"
      assert log.subject_path == "/admin/user_bans"
      assert log.body == "Updated a user ban #{ban.generated_ban_id}"
    end

    test "an admin updates the ban" do
      admin = admin_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, _} = Bans.update_user_ban(actor(admin), ban.id, %{"reason" => "Changed"})
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.update_user_ban(actor(moderator), ban.id, %{"reason" => ""})

      assert moderation_log_count() == 0
    end

    test "an unknown id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.update_user_ban(actor(moderator), 2_147_483_647, %{"reason" => "x"}) ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.update_user_ban(actor(moderator), "abc", %{"reason" => "x"}) ==
               {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = user_ban_fixture()

      assert Bans.update_user_ban(actor(confirmed_user_fixture()), ban.id, %{"reason" => "x"}) ==
               {:error, :unauthorized}
    end
  end

  describe "delete_user_ban/2" do
    test "an admin deletes the ban and a moderation log is written" do
      admin = admin_user_fixture()
      ban = user_ban_fixture()

      assert {:ok, deleted} = Bans.delete_user_ban(actor(admin), ban.id)
      assert deleted.id == ban.id
      refute Repo.get(Bans.User, ban.id)

      log = only_moderation_log!()
      assert log.user_id == admin.id
      assert log.type == "Admin.UserBan:delete"
      assert log.subject_path == "/admin/user_bans"
      assert log.body == "Deleted a user ban #{ban.generated_ban_id}"
    end

    test "a moderator with a real ban id is not authorized to delete" do
      # Deleting is admin-only; a moderator passes the module-level authorize and
      # loads the ban, then fails the admin-only delete check.
      moderator = moderator_user_fixture()
      ban = user_ban_fixture()

      assert Bans.delete_user_ban(actor(moderator), ban.id) == {:error, :unauthorized}
      assert Repo.get(Bans.User, ban.id)
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown id is not found, not unauthorized" do
      # The load runs before the admin-only delete check, so a missing ban is
      # not_found even for a moderator who could never delete it.
      moderator = moderator_user_fixture()
      assert Bans.delete_user_ban(actor(moderator), 2_147_483_647) == {:error, :not_found}
    end

    test "an admin with an unknown id is not found" do
      admin = admin_user_fixture()
      assert Bans.delete_user_ban(actor(admin), 2_147_483_647) == {:error, :not_found}
    end

    test "a non-castable id is not found for a moderator" do
      moderator = moderator_user_fixture()
      assert Bans.delete_user_ban(actor(moderator), "abc") == {:error, :not_found}
    end

    test "a non-castable id is not found for an admin" do
      admin = admin_user_fixture()
      assert Bans.delete_user_ban(actor(admin), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = user_ban_fixture()

      assert Bans.delete_user_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      ban = user_ban_fixture()
      assert Bans.delete_user_ban(actor(), ban.id) == {:error, :unauthorized}
    end
  end
end
