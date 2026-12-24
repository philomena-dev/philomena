defmodule Philomena.BansTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.BansFixtures
  import Philomena.UserIpsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Bans

  # Stamps created_at directly so the newest-first ordering can be observed
  # without relying on insertion timing.
  defp set_created_at(schema, id, created_at) do
    schema
    |> where(id: ^id)
    |> Repo.update_all(set: [created_at: created_at])
  end

  describe "subnet_bans_for_ip/1" do
    test "returns a subnet ban whose specification contains the address" do
      ban = subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})

      assert ban.id in Enum.map(Bans.subnet_bans_for_ip(inet("203.0.113.50")), & &1.id)
    end

    test "excludes a subnet ban that does not contain the address" do
      subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})

      assert Bans.subnet_bans_for_ip(inet("198.51.100.1")) == []
    end

    test "orders matching bans newest first" do
      older = subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})
      newer = subnet_ban_fixture(%{"specification" => "203.0.113.0/25"})

      set_created_at(Bans.Subnet, older.id, ~U[2020-01-01 00:00:00Z])
      set_created_at(Bans.Subnet, newer.id, ~U[2024-01-01 00:00:00Z])

      ids = Enum.map(Bans.subnet_bans_for_ip(inet("203.0.113.50")), & &1.id)
      assert Enum.find_index(ids, &(&1 == newer.id)) < Enum.find_index(ids, &(&1 == older.id))
    end
  end

  describe "fingerprint_bans_for/1" do
    test "returns a fingerprint ban matching the fingerprint" do
      ban = fingerprint_ban_fixture(%{"fingerprint" => "c0ffee1234"})

      assert ban.id in Enum.map(Bans.fingerprint_bans_for("c0ffee1234"), & &1.id)
    end

    test "excludes a ban for a different fingerprint" do
      fingerprint_ban_fixture(%{"fingerprint" => "c0ffee1234"})

      assert Bans.fingerprint_bans_for("deadbeef") == []
    end

    test "orders matching bans newest first" do
      older = fingerprint_ban_fixture(%{"fingerprint" => "abc123"})
      newer = fingerprint_ban_fixture(%{"fingerprint" => "abc123"})

      set_created_at(Bans.Fingerprint, older.id, ~U[2020-01-01 00:00:00Z])
      set_created_at(Bans.Fingerprint, newer.id, ~U[2024-01-01 00:00:00Z])

      ids = Enum.map(Bans.fingerprint_bans_for("abc123"), & &1.id)
      assert ids == [newer.id, older.id]
    end
  end

  describe "shared ban-management contracts" do
    test "a ban takes precedence over authorization for every ban creation flow" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      banned_actor = actor(moderator, ban: %{active: true})

      assert Bans.create_user_ban(banned_actor, target.id, valid_user_ban_attrs()) ==
               {:error, :ban}

      assert Bans.create_subnet_ban(banned_actor, valid_subnet_ban_attrs()) ==
               {:error, :ban}

      assert Bans.create_fingerprint_ban(banned_actor, valid_fingerprint_ban_attrs()) ==
               {:error, :ban}

      assert moderation_log_count() == 0
    end

    test "a missing fingerprint rejects every ban creation flow" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      unattributed_actor = actor(moderator, fingerprint: nil)

      assert Bans.create_user_ban(unattributed_actor, target.id, valid_user_ban_attrs()) ==
               {:error, :unauthorized}

      assert Bans.create_subnet_ban(unattributed_actor, valid_subnet_ban_attrs()) ==
               {:error, :unauthorized}

      assert Bans.create_fingerprint_ban(unattributed_actor, valid_fingerprint_ban_attrs()) ==
               {:error, :unauthorized}

      assert moderation_log_count() == 0
    end

    test "malformed member IDs are not found before authorization for all ban kinds" do
      user_actor = actor(confirmed_user_fixture())

      assert Bans.edit_user_ban(user_actor, "bad-id") == {:error, :not_found}
      assert Bans.update_user_ban(user_actor, "bad-id", %{}) == {:error, :not_found}
      assert Bans.delete_user_ban(user_actor, "bad-id") == {:error, :not_found}

      assert Bans.edit_subnet_ban(user_actor, "bad-id") == {:error, :not_found}
      assert Bans.update_subnet_ban(user_actor, "bad-id", %{}) == {:error, :not_found}
      assert Bans.delete_subnet_ban(user_actor, "bad-id") == {:error, :not_found}

      assert Bans.edit_fingerprint_ban(user_actor, "bad-id") ==
               {:error, :not_found}

      assert Bans.update_fingerprint_ban(user_actor, "bad-id", %{}) ==
               {:error, :not_found}

      assert Bans.delete_fingerprint_ban(user_actor, "bad-id") == {:error, :not_found}
    end
  end

  describe "find/3" do
    test "an anonymous request prefers a subnet ban over a fingerprint ban" do
      fingerprint = "d015c342859dde3"
      _fingerprint_ban = fingerprint_ban_fixture(%{"fingerprint" => fingerprint})
      _subnet_ban = subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})

      assert %{type: "Subnet"} = Bans.find(nil, inet("203.0.113.50"), fingerprint)
    end

    test "a signed-in request ignores matching subnet and fingerprint bans" do
      user = confirmed_user_fixture()
      fingerprint = "d015c342859dde3"
      _fingerprint_ban = fingerprint_ban_fixture(%{"fingerprint" => fingerprint})
      _subnet_ban = subnet_ban_fixture(%{"specification" => "203.0.113.0/24"})

      assert Bans.find(user, inet("203.0.113.50"), fingerprint) == nil
    end

    test "a signed-in request returns its user ban" do
      user = confirmed_user_fixture()
      _user_ban = user_ban_fixture(user)

      assert %{type: "User"} = Bans.find(user, inet("203.0.113.50"), "d015c342859dde3")
    end

    test "the newest matching ban wins within one ban kind" do
      fingerprint = "d015c342859dde3"
      older = fingerprint_ban_fixture(%{"fingerprint" => fingerprint, "reason" => "older"})
      newer = fingerprint_ban_fixture(%{"fingerprint" => fingerprint, "reason" => "newer"})

      set_created_at(Bans.Fingerprint, older.id, ~U[2020-01-01 00:00:00Z])
      set_created_at(Bans.Fingerprint, newer.id, ~U[2024-01-01 00:00:00Z])

      assert %{generated_ban_id: generated_ban_id} = Bans.find(nil, nil, fingerprint)
      assert generated_ban_id == newer.generated_ban_id
    end

    test "an identity with no attributes has no ban" do
      assert Bans.find(nil, nil, nil) == nil
    end
  end
end
