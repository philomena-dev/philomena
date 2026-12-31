defmodule Philomena.Users.CompromisedPasswordTest do
  use Philomena.DataCase, async: false

  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures
  import PhilomenaProxy.PwnedPasswordsHelpers

  alias Philomena.Users
  alias Philomena.Users.User

  @password "compromised password"
  @error "has been compromised in a data breach"

  describe "registration" do
    setup :enable_pwned_passwords

    test "flags a compromised password on the form and rejects the registration" do
      stub_password_count(@password, 1)
      email = unique_user_email()
      attrs = %{name: email, email: email, password: @password}

      assert {:ok, form} = Users.new_registration(actor(), %User{}, attrs)
      assert errors_on(form).password == [@error]

      assert {:error, changeset} = Users.create_registration(actor(), attrs)
      assert errors_on(changeset).password == [@error]
      refute Users.get_user_by_email(email)
    end
  end

  describe "password changes" do
    setup do
      user = confirmed_user_fixture()
      %{user: user, session: Users.generate_user_session_token(user)}
    end

    setup :enable_pwned_passwords

    test "flags a compromised password on the form and rejects the change", %{
      user: user,
      session: session
    } do
      stub_password_count(@password, 1)
      attrs = %{password: @password}

      assert errors_on(Users.edit_password(user, attrs)).password == [@error]

      assert {:error, changeset} = Users.update_password(user, valid_user_password(), attrs)
      assert errors_on(changeset).password == [@error]
      assert Repo.reload!(user).hashed_password == user.hashed_password
      assert Users.get_user_by_session_token(session)
    end

    test "rejects a compromised reset password without invalidating sessions", %{
      user: user,
      session: session
    } do
      stub_password_count(@password, 1)

      assert {:error, changeset} = Users.update_password(user, %{password: @password})
      assert errors_on(changeset).password == [@error]
      assert Repo.reload!(user).hashed_password == user.hashed_password
      assert Users.get_user_by_session_token(session)
    end
  end
end
