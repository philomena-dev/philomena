defmodule Philomena.TotpHelpers do
  alias Philomena.Users.User

  def valid_totp_code(user) do
    user
    |> User.totp_secret()
    |> Base.decode32!()
    |> NimbleTOTP.verification_code()
  end
end
