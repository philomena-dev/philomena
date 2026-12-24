defmodule Philomena.Bans.SubnetTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.BansFixtures
  import Philomena.UsersFixtures

  alias Philomena.Bans

  @pagination %{page_number: 1, page_size: 25}

  describe "list_subnet_bans/3" do
    test "a moderator gets the paginated subnet bans" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()

      assert {:ok, page, _changeset} = Bans.list_subnet_bans(actor(moderator), %{}, @pagination)
      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "the bq branch matches a ban by its generated ban id" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()
      _other = subnet_ban_fixture()

      assert {:ok, page, _changeset} =
               Bans.list_subnet_bans(
                 actor(moderator),
                 %{"bq" => ban.generated_ban_id},
                 @pagination
               )

      assert Enum.map(page.entries, & &1.id) == [ban.id]
    end

    test "the ip branch matches a subnet ban containing the address" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})

      assert {:ok, page, _changeset} =
               Bans.list_subnet_bans(actor(moderator), %{"ip" => "203.0.113.50"}, @pagination)

      assert ban.id in Enum.map(page.entries, & &1.id)
    end

    test "an invalid ip in the ip branch returns a changeset error" do
      moderator = moderator_user_fixture()

      assert {:error, changeset} =
               Bans.list_subnet_bans(actor(moderator), %{"ip" => "not-an-ip"}, @pagination)

      assert {"is invalid", _opts} = changeset.errors[:ip]
    end

    test "a regular user is not authorized" do
      assert Bans.list_subnet_bans(actor(confirmed_user_fixture()), %{}, @pagination) ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.list_subnet_bans(actor(), %{}, @pagination) == {:error, :unauthorized}
    end
  end

  describe "new_subnet_ban/2" do
    test "a moderator gets a blank changeset for a nil specification" do
      moderator = moderator_user_fixture()

      assert {:ok, %Ecto.Changeset{} = changeset} = Bans.new_subnet_ban(actor(moderator), nil)
      assert Ecto.Changeset.get_field(changeset, :specification) == nil
    end

    test "a moderator gets a changeset prefilled with a valid specification" do
      moderator = moderator_user_fixture()

      assert {:ok, %Ecto.Changeset{} = changeset} =
               Bans.new_subnet_ban(actor(moderator), "203.0.113.0/24")

      refute is_nil(Ecto.Changeset.get_field(changeset, :specification))
    end

    test "an invalid specification is returned in the changeset" do
      moderator = moderator_user_fixture()

      assert {:ok, changeset} = Bans.new_subnet_ban(actor(moderator), "not-an-ip")
      assert {"is invalid", _opts} = changeset.errors[:specification]
    end

    test "a regular user is not authorized even with an invalid specification" do
      # Authorization runs ahead of validation, so an unprivileged actor gets
      # the unauthorized error rather than a changeset.
      assert Bans.new_subnet_ban(actor(confirmed_user_fixture()), "not-an-ip") ==
               {:error, :unauthorized}
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.new_subnet_ban(actor(), "203.0.113.0/24") == {:error, :unauthorized}
    end
  end

  describe "create_subnet_ban/2" do
    test "a moderator creates a ban and a moderation log is written" do
      moderator = moderator_user_fixture()

      assert {:ok, ban} = Bans.create_subnet_ban(actor(moderator), valid_subnet_ban_attrs())

      log = only_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Admin.SubnetBan:create"
      assert log.subject_path == "/admin/subnet_bans"
      assert log.body == "Created a subnet ban #{ban.generated_ban_id}"
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.create_subnet_ban(actor(moderator), %{
                 valid_subnet_ban_attrs()
                 | "reason" => ""
               })

      assert moderation_log_count() == 0
    end

    test "a regular user is not authorized and creates nothing" do
      assert Bans.create_subnet_ban(actor(confirmed_user_fixture()), valid_subnet_ban_attrs()) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "an anonymous visitor is not authorized" do
      assert Bans.create_subnet_ban(actor(), valid_subnet_ban_attrs()) == {:error, :unauthorized}
    end
  end

  describe "edit_subnet_ban/2" do
    test "a moderator loads the ban" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()

      assert {:ok, {loaded, %Ecto.Changeset{}}} =
               Bans.edit_subnet_ban(actor(moderator), ban.id)

      assert loaded.id == ban.id
    end

    test "an unknown id is not found for a moderator" do
      moderator = moderator_user_fixture()

      assert Bans.edit_subnet_ban(actor(moderator), 2_147_483_647) ==
               {:error, :not_found}
    end

    test "an unknown id is not found for an admin" do
      admin = admin_user_fixture()
      assert Bans.edit_subnet_ban(actor(admin), 2_147_483_647) == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      moderator = moderator_user_fixture()
      assert Bans.edit_subnet_ban(actor(moderator), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = subnet_ban_fixture()

      assert Bans.edit_subnet_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end
  end

  describe "update_subnet_ban/3" do
    test "a moderator updates the ban and a moderation log is written" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()

      assert {:ok, updated} =
               Bans.update_subnet_ban(actor(moderator), ban.id, %{"reason" => "Changed"})

      assert updated.reason == "Changed"

      log = only_moderation_log!()
      assert log.type == "Admin.SubnetBan:update"
      assert log.subject_path == "/admin/subnet_bans"
      assert log.body == "Updated a subnet ban #{ban.generated_ban_id}"
    end

    test "invalid attributes return a changeset and write no log" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Bans.update_subnet_ban(actor(moderator), ban.id, %{"reason" => ""})

      assert moderation_log_count() == 0
    end

    test "an unknown id is not found" do
      moderator = moderator_user_fixture()

      assert Bans.update_subnet_ban(actor(moderator), 2_147_483_647, %{"reason" => "x"}) ==
               {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = subnet_ban_fixture()

      assert Bans.update_subnet_ban(actor(confirmed_user_fixture()), ban.id, %{"reason" => "x"}) ==
               {:error, :unauthorized}
    end
  end

  describe "delete_subnet_ban/2" do
    test "an admin deletes the ban and a moderation log is written" do
      admin = admin_user_fixture()
      ban = subnet_ban_fixture()

      assert {:ok, deleted} = Bans.delete_subnet_ban(actor(admin), ban.id)
      assert deleted.id == ban.id
      refute Repo.get(Bans.Subnet, ban.id)

      log = only_moderation_log!()
      assert log.type == "Admin.SubnetBan:delete"
      assert log.subject_path == "/admin/subnet_bans"
      assert log.body == "Deleted a subnet ban #{ban.generated_ban_id}"
    end

    test "a moderator with a real ban id is not authorized to delete" do
      moderator = moderator_user_fixture()
      ban = subnet_ban_fixture()

      assert Bans.delete_subnet_ban(actor(moderator), ban.id) == {:error, :unauthorized}
      assert Repo.get(Bans.Subnet, ban.id)
      assert moderation_log_count() == 0
    end

    test "a moderator with an unknown id is not found" do
      moderator = moderator_user_fixture()
      assert Bans.delete_subnet_ban(actor(moderator), 2_147_483_647) == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      admin = admin_user_fixture()
      assert Bans.delete_subnet_ban(actor(admin), "abc") == {:error, :not_found}
    end

    test "a regular user is not authorized" do
      ban = subnet_ban_fixture()

      assert Bans.delete_subnet_ban(actor(confirmed_user_fixture()), ban.id) ==
               {:error, :unauthorized}
    end
  end
end
