defmodule PhilomenaProxy.PwnedPasswordsHelpers do
  @moduledoc """
  Enables and stubs Pwned Passwords lookups for synchronous tests.
  """

  import ExUnit.Assertions, only: [assert: 1]
  import ExUnit.Callbacks, only: [on_exit: 1]

  def enable_pwned_passwords(%{async: false}) do
    previous = Application.fetch_env!(:philomena, :pwned_passwords)

    on_exit(fn -> Application.put_env(:philomena, :pwned_passwords, previous) end)

    Application.put_env(:philomena, :pwned_passwords, true)
  end

  def stub_password_count(password, count) do
    <<prefix::binary-size(5), suffix::binary>> =
      :sha
      |> :crypto.hash(password)
      |> Base.encode16()

    Req.Test.stub(PhilomenaProxy.Http, fn request ->
      assert request.request_path == "/range/#{prefix}"
      Req.Test.text(request, "#{suffix}:#{count}\r\n")
    end)
  end
end
