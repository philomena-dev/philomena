defmodule Philomena.Users.ProfileTest do
  use Philomena.DataCase, async: true

  import Philomena.ImagesFixtures, only: [media_png_upload: 0]
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.UserIpsFixtures
  import Philomena.UserFingerprintsFixtures
  import Philomena.RulesFixtures

  alias Philomena.Users
  alias Philomena.Reports.Report
  alias Philomena.Users.{AliasMatches, User}

  @ban actor_ban()

  # A confirmed user with a role and, optionally, a secondary role and the
  # hide-default-role flag, in the shape the staff page groups on.
  defp staff_user(role, opts \\ []) do
    confirmed_user_fixture()
    |> Ecto.Changeset.change(
      role: role,
      secondary_role: Keyword.get(opts, :secondary_role),
      hide_default_role: Keyword.get(opts, :hide_default_role, false)
    )
    |> Repo.update!()
  end

  # A confirmed user reloaded from the database, so its last_renamed_at carries
  # the 1970 column default the way a request-loaded actor does. A freshly
  # inserted struct instead has last_renamed_at nil, which the :change_username
  # ability's DateTime.diff cannot handle - the request pipeline never sees that
  # struct.
  defp renameable_user do
    Users.fetch_user_for_worker!(confirmed_user_fixture().id)
  end

  # A user whose rename window is closed: last_renamed_at is now, so the
  # :change_username ability (which requires the last rename to be over 90 days
  # ago) refuses.
  defp recently_renamed_user do
    confirmed_user_fixture()
    |> Ecto.Changeset.change(last_renamed_at: DateTime.utc_now(:second))
    |> Repo.update!()
  end

  describe "load_profile/2" do
    test "loads an active profile for an actor" do
      user = confirmed_user_fixture()

      assert {:ok, loaded} = Users.load_profile(actor(), user.slug)
      assert loaded.id == user.id
    end

    test "loads deactivated profiles for all viewers and rejects missing profiles" do
      user = deactivated_user_fixture()

      for viewer <- [
            actor(),
            actor(confirmed_user_fixture()),
            actor(moderator_user_fixture()),
            actor(admin_user_fixture())
          ] do
        assert Users.load_profile(viewer, "missing-profile") == {:error, :not_found}
        assert {:ok, loaded} = Users.load_profile(viewer, user.slug)
        assert loaded.id == user.id
      end
    end
  end

  describe "show_profile/2" do
    test "loads an active profile and its public associations" do
      user = confirmed_user_fixture()

      assert {:ok, loaded} = Users.show_profile(actor(), user.id)
      assert loaded.id == user.id
      assert is_list(loaded.public_links)
      assert is_list(loaded.awards)
    end

    test "loads a deactivated profile by ID" do
      user = deactivated_user_fixture()

      assert {:ok, loaded} = Users.show_profile(actor(), user.id)
      assert loaded.id == user.id
    end

    test "normalizes malformed and missing IDs to not-found" do
      for viewer <- [actor(), actor(confirmed_user_fixture()), actor(admin_user_fixture())],
          id <- ["not-an-id", -1] do
        assert Users.show_profile(viewer, id) == {:error, :not_found}
      end
    end
  end

  describe "edit_profile_description/2" do
    test "the profile owner may edit their own description" do
      user = confirmed_user_fixture()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_profile_description(actor(user), user.slug)

      assert loaded.id == user.id
    end

    test "a moderator may edit another user's description" do
      user = confirmed_user_fixture()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_profile_description(actor(moderator_user_fixture()), user.slug)

      assert loaded.id == user.id
    end

    test "an unrelated user may not edit another user's description" do
      user = confirmed_user_fixture()

      assert Users.edit_profile_description(actor(confirmed_user_fixture()), user.slug) ==
               {:error, :unauthorized}
    end

    test "a banned actor is rejected before any authorization" do
      user = confirmed_user_fixture()

      assert Users.edit_profile_description(actor(user, ban: @ban), user.slug) ==
               {:error, :ban}
    end

    test "an actor without a fingerprint still gets the form" do
      user = confirmed_user_fixture()

      assert {:ok, _} = Users.edit_profile_description(actor(user, fingerprint: nil), user.slug)
    end

    test "an unknown slug is not-found before instance authorization" do
      assert Users.edit_profile_description(
               actor(moderator_user_fixture()),
               "no-such-user"
             ) ==
               {:error, :not_found}

      assert Users.edit_profile_description(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "update_profile_description/3" do
    test "the owner updates their description" do
      user = confirmed_user_fixture()

      assert {:ok, updated} =
               Users.update_profile_description(actor(user), user.slug, %{
                 "description" => "New bio text"
               })

      assert updated.id == user.id
      assert Users.fetch_user_for_worker!(user.id).description == "New bio text"
    end

    test "files one report when the profile becomes unapproved" do
      user = confirmed_user_fixture()
      rule_fixture(name: "Review")

      assert {:ok, _updated} =
               Users.update_profile_description(actor(user), user.slug, %{
                 "description" => "https://outside.example/profile"
               })

      assert Repo.aggregate(Report, :count) == 1

      assert {:ok, _updated} =
               Users.update_profile_description(actor(user), user.slug, %{
                 "description" => "https://another-outside.example/profile"
               })

      assert Repo.aggregate(Report, :count) == 1
    end

    test "a banned actor is rejected" do
      user = confirmed_user_fixture()

      assert Users.update_profile_description(actor(user, ban: @ban), user.slug, %{
               "description" => "New bio text"
             }) == {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized" do
      user = confirmed_user_fixture()

      assert Users.update_profile_description(actor(user, fingerprint: nil), user.slug, %{
               "description" => "New bio text"
             }) == {:error, :unauthorized}
    end

    test "an unrelated user may not update another user's description" do
      user = confirmed_user_fixture()

      assert Users.update_profile_description(actor(confirmed_user_fixture()), user.slug, %{
               "description" => "New bio text"
             }) == {:error, :unauthorized}
    end
  end

  describe "edit_profile_scratchpad/2" do
    test "a moderator may edit the scratchpad" do
      user = confirmed_user_fixture()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_profile_scratchpad(actor(moderator_user_fixture()), user.slug)

      assert loaded.id == user.id
    end

    test "an assistant may edit the scratchpad" do
      user = confirmed_user_fixture()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_profile_scratchpad(actor(assistant_user_fixture()), user.slug)

      assert loaded.id == user.id
    end

    test "a regular user may not edit the scratchpad" do
      user = confirmed_user_fixture()

      assert Users.edit_profile_scratchpad(actor(confirmed_user_fixture()), user.slug) ==
               {:error, :unauthorized}
    end

    test "a banned actor is rejected before the mod-note check" do
      user = confirmed_user_fixture()

      assert Users.edit_profile_scratchpad(
               actor(moderator_user_fixture(), ban: @ban),
               user.slug
             ) == {:error, :ban}
    end

    test "an actor without a fingerprint still gets the form" do
      user = confirmed_user_fixture()

      assert {:ok, _} =
               Users.edit_profile_scratchpad(
                 actor(moderator_user_fixture(), fingerprint: nil),
                 user.slug
               )
    end

    test "a permitted actor naming an unknown slug is not-found" do
      assert Users.edit_profile_scratchpad(
               actor(moderator_user_fixture()),
               "no-such-user"
             ) ==
               {:error, :not_found}
    end
  end

  describe "update_profile_scratchpad/3" do
    test "a moderator updates the scratchpad" do
      user = confirmed_user_fixture()

      assert {:ok, updated} =
               Users.update_profile_scratchpad(actor(moderator_user_fixture()), user.slug, %{
                 "scratchpad" => "Mod notes here"
               })

      assert updated.id == user.id
      assert Users.fetch_user_for_worker!(user.id).scratchpad == "Mod notes here"
    end

    test "a regular user may not update the scratchpad" do
      user = confirmed_user_fixture()

      assert Users.update_profile_scratchpad(actor(confirmed_user_fixture()), user.slug, %{
               "scratchpad" => "Mod notes here"
             }) == {:error, :unauthorized}
    end

    test "a banned actor is rejected" do
      user = confirmed_user_fixture()

      assert Users.update_profile_scratchpad(
               actor(moderator_user_fixture(), ban: @ban),
               user.slug,
               %{
                 "scratchpad" => "Mod notes here"
               }
             ) == {:error, :ban}
    end
  end

  describe "list_profile_aliases/2" do
    test "a moderator sees a user sharing only an IP under ip_matches" do
      subject = confirmed_user_fixture()
      alias_user = confirmed_user_fixture()
      user_ip_fixture(subject, "203.0.113.70")
      user_ip_fixture(alias_user, "203.0.113.70")

      assert {:ok, %AliasMatches{} = matches} =
               Users.list_profile_aliases(actor(moderator_user_fixture()), subject.slug)

      assert alias_user.id in Enum.map(matches.ip_matches, & &1.id)
      refute alias_user.id in Enum.map(matches.fp_matches, & &1.id)
      refute alias_user.id in Enum.map(matches.both_matches, & &1.id)
    end

    test "a moderator sees a user sharing only a fingerprint under fp_matches" do
      subject = confirmed_user_fixture()
      alias_user = confirmed_user_fixture()
      user_fingerprint_fixture(subject, "aliasfp70")
      user_fingerprint_fixture(alias_user, "aliasfp70")

      assert {:ok, %AliasMatches{} = matches} =
               Users.list_profile_aliases(actor(moderator_user_fixture()), subject.slug)

      assert alias_user.id in Enum.map(matches.fp_matches, & &1.id)
      refute alias_user.id in Enum.map(matches.ip_matches, & &1.id)
    end

    test "a moderator sees a user sharing both an IP and a fingerprint under both_matches" do
      subject = confirmed_user_fixture()
      alias_user = confirmed_user_fixture()
      user_ip_fixture(subject, "203.0.113.71")
      user_ip_fixture(alias_user, "203.0.113.71")
      user_fingerprint_fixture(subject, "aliasfp71")
      user_fingerprint_fixture(alias_user, "aliasfp71")

      assert {:ok, %AliasMatches{} = matches} =
               Users.list_profile_aliases(actor(moderator_user_fixture()), subject.slug)

      assert alias_user.id in Enum.map(matches.both_matches, & &1.id)
      refute alias_user.id in Enum.map(matches.ip_matches, & &1.id)
      refute alias_user.id in Enum.map(matches.fp_matches, & &1.id)
    end

    test "a regular user may not load alias matches" do
      assert Users.list_profile_aliases(
               actor(confirmed_user_fixture()),
               confirmed_user_fixture().slug
             ) ==
               {:error, :unauthorized}
    end

    test "an unknown slug is not-found before instance authorization" do
      assert Users.list_profile_aliases(actor(moderator_user_fixture()), "no-such-user") ==
               {:error, :not_found}

      assert Users.list_profile_aliases(actor(admin_user_fixture()), "no-such-user") ==
               {:error, :not_found}
    end
  end

  describe "staff_categories/0" do
    test "groups an admin under Administrators" do
      admin = staff_user("admin")

      categories = Users.staff_categories()
      assert admin.id in Enum.map(categories[:administrators], & &1.id)
    end

    test "groups a plain moderator under Moderators" do
      mod = staff_user("moderator")

      categories = Users.staff_categories()
      assert mod.id in Enum.map(categories[:moderators], & &1.id)
      refute mod.id in Enum.map(categories[:administrators], & &1.id)
    end

    test "groups a plain assistant under Assistants" do
      assistant = staff_user("assistant")

      categories = Users.staff_categories()
      assert assistant.id in Enum.map(categories[:assistants], & &1.id)
    end

    test "groups a Site Developer under Technical Team by secondary role" do
      dev = staff_user("moderator", secondary_role: "Site Developer")

      categories = Users.staff_categories()
      assert dev.id in Enum.map(categories[:developers], & &1.id)
      # A distinguishing secondary role takes the user out of Moderators.
      refute dev.id in Enum.map(categories[:moderators], & &1.id)
    end

    test "groups a Public Relations staffer under Public Relations" do
      pr = staff_user("moderator", secondary_role: "Public Relations")

      categories = Users.staff_categories()
      assert pr.id in Enum.map(categories[:public_relations], & &1.id)
    end

    test "shows a staff member who hides their default role with no distinguishing secondary role" do
      hidden = staff_user("moderator", hide_default_role: true)

      all_listed =
        Users.staff_categories()
        |> Enum.flat_map(fn {_category, users} -> Enum.map(users, & &1.id) end)

      assert hidden.id in all_listed
    end

    test "does not list ordinary users" do
      user = confirmed_user_fixture()

      all_listed =
        Users.staff_categories()
        |> Enum.flat_map(fn {_category, users} -> Enum.map(users, & &1.id) end)

      refute user.id in all_listed
    end
  end

  describe "edit_name/1" do
    test "returns a changeset for a user whose rename window is open" do
      user = renameable_user()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_name(actor(user))

      assert loaded.id == user.id
    end

    test "a banned actor is rejected before authorization" do
      user = confirmed_user_fixture()

      assert Users.edit_name(actor(user, ban: @ban)) == {:error, :ban}
    end

    test "an actor without a fingerprint still gets the form" do
      user = renameable_user()

      assert {:ok, _} = Users.edit_name(actor(user, fingerprint: nil))
    end

    test "a user who renamed within the window is unauthorized" do
      user = recently_renamed_user()

      assert Users.edit_name(actor(user)) == {:error, :unauthorized}
    end
  end

  describe "update_name/2" do
    test "renames the acting user and records the change in history" do
      user = renameable_user()
      old_name = user.name

      assert {:ok, updated} = Users.update_name(actor(user), %{"name" => "renamed_user_ok"})
      assert updated.name == "renamed_user_ok"
      assert Users.fetch_user_for_worker!(user.id).name == "renamed_user_ok"

      assert Repo.get_by(Philomena.UserNameChanges.UserNameChange,
               user_id: user.id,
               name: old_name
             )
    end

    test "a banned actor is rejected" do
      user = confirmed_user_fixture()

      assert Users.update_name(actor(user, ban: @ban), %{"name" => "renamed_user_ban"}) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized" do
      user = confirmed_user_fixture()

      assert Users.update_name(actor(user, fingerprint: nil), %{"name" => "renamed_user_fp"}) ==
               {:error, :unauthorized}
    end

    test "a user whose rename window is closed is unauthorized" do
      user = recently_renamed_user()

      assert Users.update_name(actor(user), %{"name" => "renamed_user_window"}) ==
               {:error, :unauthorized}
    end

    test "a blank name is a rejected changeset" do
      user = renameable_user()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.update_name(actor(user), %{"name" => ""})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "the current name is rejected without consuming the rename attempt" do
      user = renameable_user()

      for name <- [user.name, "  #{user.name}  "] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 Users.update_name(actor(user), %{"name" => name})

        assert %{name: ["must be different from your current name"]} = errors_on(changeset)
        stored = Users.fetch_user_for_worker!(user.id)
        assert stored.name == user.name
        assert stored.last_renamed_at == user.last_renamed_at
        refute Repo.get_by(Philomena.UserNameChanges.UserNameChange, user_id: user.id)
      end

      assert {:ok, _} = Users.update_name(actor(user), %{"name" => "actually_renamed"})
    end

    test "a case variant of another user's name is a rejected changeset" do
      %{name: taken} = user_fixture(%{name: "TakenName#{System.unique_integer([:positive])}"})
      user = renameable_user()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.update_name(actor(user), %{"name" => String.upcase(taken)})

      assert %{name: ["has already been taken"]} = errors_on(changeset)

      stored = Users.fetch_user_for_worker!(user.id)
      assert stored.name == user.name
      assert stored.slug == user.slug

      refute Repo.get_by(Philomena.UserNameChanges.UserNameChange, user_id: user.id)
    end

    test "changing only the letter case of the user's own name succeeds" do
      name = "OwnName#{System.unique_integer([:positive])}"
      user = Users.fetch_user_for_worker!(confirmed_user_fixture(%{name: name}).id)
      recased = String.upcase(name)

      assert {:ok, %User{} = updated} = Users.update_name(actor(user), %{"name" => recased})
      assert updated.name == recased
      assert updated.slug == recased

      stored = Users.fetch_user_for_worker!(user.id)
      assert stored.name == recased
      assert stored.slug == recased

      assert Repo.get_by(Philomena.UserNameChanges.UserNameChange, user_id: user.id, name: name)
    end
  end

  describe "edit_avatar/1" do
    test "returns the avatar form changeset for a normal actor" do
      user = confirmed_user_fixture()

      assert {:ok, %Ecto.Changeset{data: loaded}} =
               Users.edit_avatar(actor(user))

      assert loaded.id == user.id
    end

    test "a banned actor is rejected" do
      user = confirmed_user_fixture()

      assert Users.edit_avatar(actor(user, ban: @ban)) == {:error, :ban}
    end

    test "an actor without a fingerprint still gets the form" do
      user = confirmed_user_fixture()

      assert {:ok, _} = Users.edit_avatar(actor(user, fingerprint: nil))
    end
  end

  describe "update_avatar/2 (actor)" do
    test "uploads the acting user's avatar" do
      user = confirmed_user_fixture()

      assert {:ok, updated} =
               Users.update_avatar(actor(user), media_png_upload())

      assert updated.avatar =~ ~r/\.png$/
      assert Users.fetch_user_for_worker!(user.id).avatar =~ ~r/\.png$/
      refute Repo.exists?(Philomena.Files.Temporary)
    end

    test "a banned actor is rejected before analysis" do
      user = confirmed_user_fixture()

      assert Users.update_avatar(actor(user, ban: @ban), media_png_upload()) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before analysis" do
      user = confirmed_user_fixture()

      assert Users.update_avatar(actor(user, fingerprint: nil), media_png_upload()) ==
               {:error, :unauthorized}
    end

    test "the ban wins over a missing fingerprint" do
      user = confirmed_user_fixture()

      assert Users.update_avatar(
               actor(user, ban: @ban, fingerprint: nil),
               media_png_upload()
             ) == {:error, :ban}
    end

    test "a missing avatar file is a rejected changeset" do
      user = confirmed_user_fixture()

      assert {:error, %Ecto.Changeset{}} =
               Users.update_avatar(actor(user), nil)
    end
  end

  describe "delete_avatar/1 (actor)" do
    test "removes the acting user's avatar" do
      user = user_with_avatar_fixture()

      assert {:ok, updated} = Users.delete_avatar(actor(user))
      refute updated.avatar
      refute Users.fetch_user_for_worker!(user.id).avatar
    end

    test "a banned actor is rejected" do
      user = user_with_avatar_fixture()

      assert Users.delete_avatar(actor(user, ban: @ban)) == {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized" do
      user = user_with_avatar_fixture()

      assert Users.delete_avatar(actor(user, fingerprint: nil)) == {:error, :unauthorized}
    end
  end
end
