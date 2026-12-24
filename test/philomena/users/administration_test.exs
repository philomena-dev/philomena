defmodule Philomena.Users.AdministrationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Users
  alias Philomena.Roles.Role
  alias Philomena.ModerationLogs.Paths
  alias Philomena.Users.AdminUserForm

  @pagination %{page_number: 1, page_size: 25}

  describe "query_users/3" do
    test "an anonymous viewer is rejected before any search" do
      assert Users.query_users(actor(), %{}, @pagination) == {:error, :unauthorized}
    end

    test "a regular user is rejected" do
      assert Users.query_users(actor(confirmed_user_fixture()), %{}, @pagination) ==
               {:error, :unauthorized}
    end

    test "an unparsable query returns the parser's message string" do
      assert {:error, changeset} =
               Users.query_users(actor(admin_user_fixture()), %{"query" => "("}, @pagination)

      assert errors_on(changeset)[:query]
    end
  end

  describe "edit_user/2" do
    test "an admin loads the user with roles preloaded" do
      target = managed_target()
      role = Repo.insert!(%Role{name: "admin", resource_type: "Forum"})

      assert {:ok, %AdminUserForm{changeset: changeset, roles: roles}} =
               Users.edit_user(actor(admin_user_fixture()), target.slug)

      user = changeset.data

      assert user.id == target.id
      assert is_list(user.roles)
      assert changeset.data.id == target.id
      assert role.id in Enum.map(roles, & &1.id)
    end

    test "a plain moderator is rejected" do
      target = managed_target()

      assert Users.edit_user(actor(moderator_user_fixture()), target.slug) ==
               {:error, :unauthorized}
    end

    test "a User-admin role_map moderator is rejected" do
      target = managed_target()

      assert Users.edit_user(actor(user_admin_moderator()), target.slug) ==
               {:error, :unauthorized}
    end

    test "an anonymous actor is rejected" do
      target = managed_target()

      assert Users.edit_user(actor(), target.slug) == {:error, :unauthorized}
    end

    test "an unknown slug is not-found before instance authorization" do
      assert Users.edit_user(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}

      assert Users.edit_user(actor(moderator_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "update_user/3" do
    test "an admin updates the user and writes the update log" do
      target = managed_target()

      assert {:ok, updated} =
               Users.update_user(actor(admin_user_fixture()), target.slug, %{
                 "name" => target.name,
                 "email" => target.email,
                 "role" => "assistant"
               })

      assert updated.role == "assistant"
      assert Users.fetch_user_for_worker!(target.id).role == "assistant"

      log = last_moderation_log()
      assert log.type == "Admin.User:update"
      assert log.body == "Updated user details for #{target.name}"
      assert log.subject_path == Paths.profile_path(updated)
    end

    test "enqueues the rename job only when the name changes" do
      target = managed_target()
      admin = actor(admin_user_fixture())
      params = %{"name" => target.name, "email" => target.email, "role" => "user"}

      rename_jobs = fn ->
        Repo.all(
          from job in Oban.Job,
            where: job.worker == ^inspect(Philomena.Workers.UserRenameJob),
            select: job.args
        )
      end

      assert {:ok, _} = Users.update_user(admin, target.slug, params)
      assert rename_jobs.() == []

      new_name = "Renamed#{System.unique_integer([:positive])}"

      assert {:ok, _} = Users.update_user(admin, target.slug, %{params | "name" => new_name})
      assert rename_jobs.() == [%{"old_name" => target.name, "new_name" => new_name}]
    end

    test "an invalid role is a rejected changeset whose data has roles preloaded" do
      target = managed_target()

      assert {:error, %AdminUserForm{changeset: changeset}} =
               Users.update_user(actor(admin_user_fixture()), target.slug, %{
                 "name" => target.name,
                 "email" => target.email,
                 "role" => "not-a-role"
               })

      assert is_list(changeset.data.roles)
      assert Users.fetch_user_for_worker!(target.id).role == "user"
    end

    test "a case variant of another user's name is a rejected changeset" do
      %{name: taken} = managed_target("TakenName#{System.unique_integer([:positive])}")
      target = managed_target()

      assert {:error, %AdminUserForm{changeset: changeset}} =
               Users.update_user(actor(admin_user_fixture()), target.slug, %{
                 "name" => String.downcase(taken),
                 "email" => target.email,
                 "role" => target.role
               })

      assert %{name: ["has already been taken"]} = errors_on(changeset)

      stored = Users.fetch_user_for_worker!(target.id)
      assert stored.name == target.name
      assert stored.slug == target.slug
    end

    test "assigns existing role IDs and rejects malformed or missing role IDs" do
      target = managed_target()
      role = Repo.insert!(%Role{name: "admin", resource_type: "Forum"})

      valid_params = %{
        "name" => target.name,
        "email" => target.email,
        "role" => "user",
        "roles" => ["", to_string(role.id), ""]
      }

      assert {:ok, updated} =
               Users.update_user(actor(admin_user_fixture()), target.slug, valid_params)

      assert Enum.map(updated.roles, & &1.id) == [role.id]

      for invalid_id <- ["not-an-id", "2147483647"] do
        assert {:error, %AdminUserForm{changeset: changeset}} =
                 Users.update_user(
                   actor(admin_user_fixture()),
                   target.slug,
                   %{valid_params | "roles" => [invalid_id]}
                 )

        assert %{roles: ["contains an invalid role"]} = errors_on(changeset)

        assert Enum.map(
                 Users.fetch_user_for_worker!(target.id)
                 |> Repo.preload(:roles)
                 |> Map.get(:roles),
                 & &1.id
               ) ==
                 [role.id]
      end
    end

    test "a plain moderator may not update a user" do
      target = managed_target()

      assert Users.update_user(actor(moderator_user_fixture()), target.slug, %{
               "name" => target.name,
               "email" => target.email,
               "role" => "assistant"
             }) == {:error, :unauthorized}
    end

    test "a User-admin role_map moderator may not update a user" do
      target = managed_target()

      assert Users.update_user(actor(user_admin_moderator()), target.slug, %{
               "name" => target.name,
               "email" => target.email,
               "role" => "assistant"
             }) == {:error, :unauthorized}
    end

    test "an admin naming an unknown slug gets not-found" do
      assert Users.update_user(actor(admin_user_fixture()), "no-such-user", %{}) ==
               {:error, :not_found}
    end
  end
end
