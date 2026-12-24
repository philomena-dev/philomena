defmodule Philomena.Users.AuthenticationTest do
  use Philomena.DataCase, async: true

  import Philomena.UsersFixtures
  import Philomena.TotpHelpers

  alias Philomena.Users
  alias Philomena.Users.{User, UserToken}

  # Controller-shaped params for enabling or disabling TOTP: current password
  # plus a live second-factor code computed from the user's stored secret.
  defp totp_params(token) do
    %{"user" => %{"current_password" => valid_user_password(), "twofactor_token" => token}}
  end

  describe "edit_password/2" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Users.edit_password(%User{})
      assert changeset.required == [:password]
    end
  end

  describe "update_password/3" do
    setup do
      %{user: confirmed_user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Users.update_password(user, valid_user_password(), %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 200)

      {:error, changeset} =
        Users.update_password(user, valid_user_password(), %{password: too_long})

      assert "should be at most 80 character(s)" in errors_on(changeset).password
    end

    test "validates current password", %{user: user} do
      {:error, changeset} =
        Users.update_password(user, "invalid", %{password: valid_user_password()})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "updates the password", %{user: user} do
      {:ok, user} =
        Users.update_password(user, valid_user_password(), %{
          password: "new valid password"
        })

      assert is_nil(user.password)

      assert {:ok, _} =
               Users.fetch_user_by_email_and_password(user.email, "new valid password", & &1)
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Users.generate_user_session_token(user)

      {:ok, _} =
        Users.update_password(user, valid_user_password(), %{
          password: "new valid password"
        })

      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "generate_user_session_token/1" do
    setup do
      %{user: user_fixture()}
    end

    test "generates a token", %{user: user} do
      token = Users.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.context == "session"

      # Creating the same token for another user should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%UserToken{
          token: user_token.token,
          user_id: user_fixture().id,
          context: "session"
        })
      end
    end
  end

  describe "get_user_by_session_token/1" do
    setup do
      user = user_fixture()
      token = Users.generate_user_session_token(user)
      %{user: user, token: token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert session_user = Users.get_user_by_session_token(token)
      assert session_user.id == user.id
    end

    test "does not return user for invalid token" do
      refute Users.get_user_by_session_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2019-01-01 00:00:00]])
      refute Users.get_user_by_session_token(token)
    end
  end

  describe "delete_session_token/1" do
    test "deletes the token" do
      user = user_fixture()
      token = Users.generate_user_session_token(user)
      assert Users.delete_session_token(token) == :ok
      refute Users.get_user_by_session_token(token)
    end
  end

  describe "delete_user_sessions/1" do
    test "deletes all of the user's sessions" do
      user = user_fixture()
      first_token = Users.generate_user_session_token(user)
      second_token = Users.generate_user_session_token(user)
      totp_token = Users.generate_user_totp_token(user)

      assert Users.delete_user_sessions(user) == :ok
      refute Users.get_user_by_session_token(first_token)
      refute Users.get_user_by_session_token(second_token)
      refute Users.user_totp_token_valid?(user, totp_token)
    end
  end

  describe "generate_user_totp_token/1" do
    setup do
      %{user: user_fixture()}
    end

    test "generates a token", %{user: user} do
      token = Users.generate_user_totp_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.context == "totp"

      # Creating the same token for another user should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%UserToken{
          token: user_token.token,
          user_id: user_fixture().id,
          context: "totp"
        })
      end
    end
  end

  describe "user_totp_token_valid?/1" do
    setup do
      user = user_fixture()
      token = Users.generate_user_totp_token(user)
      %{user: user, token: token}
    end

    test "returns true for valid token", %{user: user, token: token} do
      assert Users.user_totp_token_valid?(user, token)
    end

    test "returns false for invalid token", %{user: user} do
      refute Users.user_totp_token_valid?(user, "oops")
    end

    test "returns false for expired token", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2019-01-01 00:00:00]])
      refute Users.user_totp_token_valid?(user, token)
    end
  end

  describe "delete_totp_token/1" do
    test "deletes the token" do
      user = user_fixture()
      token = Users.generate_user_totp_token(user)
      assert Users.delete_totp_token(token) == :ok
      refute Users.user_totp_token_valid?(user, token)
    end
  end

  describe "deliver_user_unlock_instructions/2" do
    setup do
      %{user: locked_user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Users.deliver_user_unlock_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "unlock"
    end
  end

  describe "show_unlock/1" do
    setup do
      user = locked_user_fixture()

      token =
        extract_user_token(fn url ->
          Users.deliver_user_unlock_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "unlocks the user with a valid token", %{user: user, token: token} do
      assert {:ok, unlocked_user} = Users.show_unlock(token)
      refute unlocked_user.locked_at
      refute Repo.get!(User, user.id).locked_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not confirm with invalid token", %{user: user} do
      assert Users.show_unlock("oops") == :error
      assert Repo.get!(User, user.id).locked_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not unlocked if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2020-01-01 00:00:00]])
      assert Users.show_unlock(token) == :error
      assert Repo.get!(User, user.id).locked_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "deliver_user_reset_password_instructions/2" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Users.deliver_user_reset_password_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "reset_password"
    end
  end

  describe "get_user_by_reset_password_token/2" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Users.deliver_user_reset_password_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "returns the user with valid token", %{user: %{id: id}, token: token} do
      assert %User{id: ^id} = Users.get_user_by_reset_password_token(token)
      assert Repo.get_by(UserToken, user_id: id)
    end

    test "does not return the user with invalid token", %{user: user} do
      refute Users.get_user_by_reset_password_token("oops")
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not return the user if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2020-01-01 00:00:00]])
      refute Users.get_user_by_reset_password_token(token)
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "update_password/2" do
    setup do
      %{user: confirmed_user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Users.update_password(user, %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Users.update_password(user, %{password: too_long})
      assert "should be at most 80 character(s)" in errors_on(changeset).password
    end

    test "updates the password", %{user: user} do
      {:ok, updated_user} = Users.update_password(user, %{password: "new valid password"})
      assert is_nil(updated_user.password)

      assert {:ok, _} =
               Users.fetch_user_by_email_and_password(user.email, "new valid password", & &1)
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Users.generate_user_session_token(user)
      {:ok, _} = Users.update_password(user, %{password: "new valid password"})
      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "edit_totp/1" do
    test "stores a fresh TOTP secret without enabling 2FA" do
      user = confirmed_user_fixture()
      refute user.encrypted_otp_secret

      assert {:ok, updated} = Users.edit_totp(user)
      assert updated.encrypted_otp_secret
      refute updated.otp_required_for_login
    end
  end

  describe "update_totp/2" do
    test "enables 2FA with a valid code, returning ten fresh backup codes" do
      {:ok, user} = Users.edit_totp(confirmed_user_fixture())

      assert {:ok, updated, backup_codes} =
               Users.update_totp(user, totp_params(valid_totp_code(user)))

      assert updated.otp_required_for_login
      assert length(backup_codes) == 10
      assert Enum.all?(backup_codes, &is_binary/1)
      # The persisted codes are the hashed form of the returned plaintext.
      assert length(Users.fetch_user_for_worker!(user.id).otp_backup_codes) == 10
    end

    test "disables 2FA and still returns ten fresh backup codes, clearing the stored ones" do
      user = totp_user_fixture()

      assert {:ok, updated, backup_codes} =
               Users.update_totp(user, totp_params(valid_totp_code(user)))

      refute updated.otp_required_for_login
      # Codes are regenerated even on disable, but the account keeps none.
      assert length(backup_codes) == 10
      assert Users.fetch_user_for_worker!(user.id).otp_backup_codes == []
      refute Users.fetch_user_for_worker!(user.id).encrypted_otp_secret
    end

    test "a wrong password is a rejected changeset" do
      {:ok, user} = Users.edit_totp(confirmed_user_fixture())

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.update_totp(user, %{
                 "user" => %{
                   "current_password" => "wrong password",
                   "twofactor_token" => valid_totp_code(user)
                 }
               })

      assert %{current_password: ["is invalid"]} = errors_on(changeset)
      refute Users.fetch_user_for_worker!(user.id).otp_required_for_login
    end

    test "an invalid second-factor code is a rejected changeset when enabling" do
      {:ok, user} = Users.edit_totp(confirmed_user_fixture())

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.update_totp(user, totp_params("not a code"))

      assert %{twofactor_token: ["Invalid token"]} = errors_on(changeset)
      refute Users.fetch_user_for_worker!(user.id).otp_required_for_login
    end
  end

  describe "create_session_totp/2" do
    test "accepts a valid live TOTP code" do
      user = totp_user_fixture()

      assert {:ok, %User{} = consumed} =
               Users.create_session_totp(user, %{
                 "user" => %{"twofactor_token" => valid_totp_code(user)}
               })

      assert consumed.consumed_timestep
    end

    test "accepts a backup code once, then rejects the same code" do
      {:ok, user} = Users.edit_totp(confirmed_user_fixture())

      {:ok, user, [backup_code | _rest]} =
        Users.update_totp(user, totp_params(valid_totp_code(user)))

      assert {:ok, %User{} = consumed} =
               Users.create_session_totp(user, %{
                 "user" => %{"twofactor_token" => backup_code}
               })

      # The consumed code is removed from the remaining set.
      assert length(consumed.otp_backup_codes) == 9

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.create_session_totp(consumed, %{
                 "user" => %{"twofactor_token" => backup_code}
               })

      assert %{twofactor_token: ["Invalid token"]} = errors_on(changeset)
    end

    test "rejects an invalid token" do
      user = totp_user_fixture()

      assert {:error, %Ecto.Changeset{} = changeset} =
               Users.create_session_totp(user, %{
                 "user" => %{"twofactor_token" => "not a code"}
               })

      assert %{twofactor_token: ["Invalid token"]} = errors_on(changeset)
    end
  end
end
