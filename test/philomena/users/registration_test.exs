defmodule Philomena.Users.RegistrationTest do
  use Philomena.DataCase, async: true

  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Users
  alias Philomena.Users.{Settings, User, UserToken}

  @ban actor_ban()

  defp email_changeset(:registration, email) do
    User.registration_changeset(%User{}, fn _ -> false end, %{email: email})
  end

  defp email_changeset(:email_change, email) do
    User.email_changeset(%User{}, %{email: email})
  end

  defp email_changeset(:staff_update, email) do
    User.update_changeset(%User{}, %{email: email}, [])
  end

  for operation <- [:registration, :email_change, :staff_update] do
    describe "#{operation} email validation" do
      @operation operation

      test "rejects addresses the mail renderer cannot deliver" do
        for email <- [
              "user@gmail.c",
              "user@example.123",
              "user@example.c0m",
              "user@example." <> String.duplicate("a", 65),
              "us!er@example.com",
              "üser@example.com",
              "user@ex_ample.com",
              "user@exämple.com",
              "user@example.com\n",
              "user@example.com trailing",
              "prefix user@example.com"
            ] do
          changeset = email_changeset(@operation, email)

          assert "must be valid (e.g., user@example.com)" in errors_on(changeset).email
        end
      end

      test "accepts supported characters and suffix lengths" do
        for email <- [
              "user.name_123-test@sub-domain.example.CO",
              "user@example." <> String.duplicate("a", 64)
            ] do
          changeset = email_changeset(@operation, email)

          refute Map.has_key?(errors_on(changeset), :email)
        end
      end
    end
  end

  describe "create_registration/2" do
    test "rejects banned actors" do
      assert Users.create_registration(actor(nil, ban: @ban), %{}) == {:error, :ban}
    end

    test "requires email and password to be set" do
      {:error, changeset} = Users.create_registration(actor(), %{})

      assert %{
               password: ["can't be blank"],
               email: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "validates email and password when given" do
      {:error, changeset} =
        Users.create_registration(actor(), %{email: "not valid", password: "not valid"})

      assert %{
               email: ["must be valid (e.g., user@example.com)"],
               password: ["should be at least 12 character(s)"]
             } = errors_on(changeset)
    end

    test "validates maximum values for email and password for security" do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Users.create_registration(actor(), %{email: too_long, password: too_long})

      assert "should be at most 160 character(s)" in errors_on(changeset).email
      assert "should be at most 80 character(s)" in errors_on(changeset).password
    end

    test "validates email uniqueness" do
      %{email: email} = user_fixture()

      {:error, changeset} =
        Users.create_registration(actor(), %{
          name: email,
          password: valid_user_password(),
          email: email
        })

      assert "has already been taken" in errors_on(changeset).email

      # Now try with the upper cased email too, to check that email case is ignored.
      {:error, changeset} =
        Users.create_registration(actor(), %{
          name: String.upcase(email),
          email: String.upcase(email),
          password: valid_user_password()
        })

      assert "has already been taken" in errors_on(changeset).email
    end

    test "rejects a name that differs from an existing name only by letter case" do
      %{name: name} = user_fixture(%{name: "CaseName#{System.unique_integer([:positive])}"})

      for variant <- [String.downcase(name), String.upcase(name)] do
        email = unique_user_email()

        assert {:error, %Ecto.Changeset{} = changeset} =
                 Users.create_registration(actor(), %{
                   name: variant,
                   email: email,
                   password: valid_user_password()
                 })

        assert %{name: ["has already been taken"]} = errors_on(changeset)

        assert {_message, [constraint: :unique, constraint_name: "index_users_on_lower_name"]} =
                 changeset.errors[:name]

        refute Repo.get_by(User, email: email)
        refute Repo.get_by(User, name: variant)
      end
    end

    test "registers users with a hashed password" do
      email = unique_user_email()

      {:ok, user} =
        Users.create_registration(actor(), %{
          name: email,
          email: email,
          password: valid_user_password()
        })

      assert user.email == email
      assert is_binary(user.hashed_password)
      assert is_nil(user.confirmed_at)
      assert is_nil(user.password)
    end

    test "creates the associated user_settings row" do
      email = unique_user_email()

      {:ok, user} =
        Users.create_registration(actor(), %{
          name: email,
          email: email,
          password: valid_user_password()
        })

      settings = Repo.get!(Settings, user.id)
      assert settings.user_id == user.id
      assert settings.spoiler_type == "static"
      assert settings.theme == "dark-blue"
      assert settings.images_per_page == 15

      assert %Settings{} = user.settings
      assert user.settings.user_id == user.id
    end
  end

  describe "new_registration/3" do
    test "returns a changeset" do
      assert {:ok, %Ecto.Changeset{} = changeset} = Users.new_registration(actor(), %User{})
      assert changeset.required == [:password, :email, :name]
    end

    test "rejects banned actors" do
      assert Users.new_registration(actor(nil, ban: @ban), %User{}) == {:error, :ban}
    end
  end

  describe "change_user_email/2" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Users.change_user_email(%User{})
      assert changeset.required == [:email]
    end
  end

  describe "create_email/3" do
    setup do
      %{user: user_fixture()}
    end

    test "requires email to change", %{user: user} do
      {:error, changeset} = Users.create_email(user, valid_user_password(), %{})
      assert %{email: ["did not change"]} = errors_on(changeset)
    end

    test "validates email", %{user: user} do
      {:error, changeset} =
        Users.create_email(user, valid_user_password(), %{email: "not valid"})

      assert %{email: ["must be valid (e.g., user@example.com)"]} = errors_on(changeset)
    end

    test "validates maximum value for email for security", %{user: user} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Users.create_email(user, valid_user_password(), %{email: too_long})

      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates email uniqueness", %{user: user} do
      %{email: email} = user_fixture()

      {:error, changeset} = Users.create_email(user, valid_user_password(), %{email: email})

      assert "has already been taken" in errors_on(changeset).email
    end

    test "validates current password", %{user: user} do
      {:error, changeset} = Users.create_email(user, "invalid", %{email: unique_user_email()})

      assert %{current_password: ["is not valid"]} = errors_on(changeset)
    end

    test "applies the email without persisting it", %{user: user} do
      email = unique_user_email()
      {:ok, user} = Users.create_email(user, valid_user_password(), %{email: email})
      assert user.email == email
      assert Users.fetch_user_for_worker!(user.id).email != email
    end
  end

  describe "deliver_update_email_instructions/3" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Users.deliver_update_email_instructions(user, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "change:current@example.com"
    end
  end

  describe "show_email/2" do
    setup do
      user = user_fixture()
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Users.deliver_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{user: user, token: token, email: email}
    end

    test "updates the email with a valid token", %{user: user, token: token, email: email} do
      assert Users.show_email(user, token) == :ok
      changed_user = Repo.get!(User, user.id)
      assert changed_user.email != user.email
      assert changed_user.email == email
      assert changed_user.confirmed_at
      assert changed_user.confirmed_at != user.confirmed_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email with invalid token", %{user: user} do
      assert Users.show_email(user, "oops") == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if user email changed", %{user: user, token: token} do
      assert Users.show_email(%{user | email: "current@example.com"}, token) == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2020-01-01 00:00:00]])
      assert Users.show_email(user, token) == :error
      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "deliver_user_confirmation_instructions/2" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Users.deliver_user_confirmation_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "confirm"
    end
  end

  describe "update_confirmation/2" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Users.deliver_user_confirmation_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "confirms the email with a valid token", %{user: user, token: token} do
      assert {:ok, confirmed_user} = Users.update_confirmation(token)
      assert confirmed_user.confirmed_at
      assert confirmed_user.confirmed_at != user.confirmed_at
      assert Repo.get!(User, user.id).confirmed_at
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not confirm with invalid token", %{user: user} do
      assert Users.update_confirmation("oops") == :error
      refute Repo.get!(User, user.id).confirmed_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not confirm email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [created_at: ~N[2020-01-01 00:00:00]])
      assert Users.update_confirmation(token) == :error
      refute Repo.get!(User, user.id).confirmed_at
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end
end
