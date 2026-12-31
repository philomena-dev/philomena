defmodule PhilomenaWeb.SessionController.CompromisedPasswordTest do
  use PhilomenaWeb.ConnCase, async: false

  import Philomena.UsersFixtures
  import PhilomenaProxy.PwnedPasswordsHelpers

  alias Philomena.Users

  setup do
    %{user: confirmed_user_fixture()}
  end

  describe "POST /sessions" do
    setup :enable_pwned_passwords

    test "invalidates all sessions and requires a reset for a compromised password", %{
      conn: conn,
      user: user
    } do
      password = valid_user_password()
      stub_password_count(password, 1)

      existing_session = Users.generate_user_session_token(user)

      conn =
        post(conn, ~p"/sessions", %{
          "user" => %{"email" => user.email, "password" => password}
        })

      assert redirected_to(conn) == ~p"/passwords/new"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Please reset your password"
      refute Users.get_user_by_session_token(existing_session)
    end

    test "allows login and preserves existing sessions for a padding entry", %{
      conn: conn,
      user: user
    } do
      password = valid_user_password()
      stub_password_count(password, 0)
      existing_session = Users.generate_user_session_token(user)

      conn =
        post(conn, ~p"/sessions", %{
          "user" => %{"email" => user.email, "password" => password}
        })

      assert get_session(conn, :user_token)
      assert Users.get_user_by_session_token(existing_session)
    end
  end
end
