defmodule PhilomenaWeb.SessionController.CompromisedPasswordTest do
  use PhilomenaWeb.ConnCase, async: false

  import Philomena.UsersFixtures

  alias Philomena.Users

  setup do
    %{user: confirmed_user_fixture()}
  end

  describe "POST /sessions" do
    test "invalidates all sessions and requires a reset for a compromised password", %{
      conn: conn,
      user: user
    } do
      Application.put_env(:philomena, :pwned_passwords, true)

      on_exit(fn -> Application.put_env(:philomena, :pwned_passwords, false) end)

      password = valid_user_password()

      <<prefix::binary-size(5), suffix::binary>> = :crypto.hash(:sha, password) |> Base.encode16()

      Req.Test.stub(PhilomenaProxy.Http, fn request ->
        assert request.request_path == "/range/#{prefix}"
        Req.Test.text(request, "#{suffix}:1\r\n")
      end)

      existing_session = Users.generate_user_session_token(user)

      conn =
        post(conn, ~p"/sessions", %{
          "user" => %{"email" => user.email, "password" => password}
        })

      assert redirected_to(conn) == ~p"/passwords/new"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Please reset your password"
      refute Users.get_user_by_session_token(existing_session)
    end
  end
end
