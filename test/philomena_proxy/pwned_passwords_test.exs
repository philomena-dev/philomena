defmodule PhilomenaProxy.PwnedPasswordsTest do
  use ExUnit.Case, async: false

  import PhilomenaProxy.PwnedPasswordsHelpers

  alias PhilomenaProxy.{Http, PwnedPasswords}

  # SHA-1 of "password" after the five-character prefix 5BAA6.
  @suffix "1E4C9B93F3F0682250B6CF8331B7EE68FD8"
  @other_suffix "1E4C9B93F3F0682250B6CF8331B7EE68FD9"

  test "skips the request when checks are disabled" do
    assert PwnedPasswords.check_password("password") == {:ok, 0}
    refute PwnedPasswords.password_compromised?("password")
  end

  describe "with checks enabled" do
    setup :enable_pwned_passwords

    test "requests a padded range using only the hash prefix and reads the matching count" do
      Req.Test.stub(Http, fn conn ->
        assert conn.method == "GET"
        assert Plug.Conn.request_url(conn) == "https://api.pwnedpasswords.com/range/5BAA6"
        assert Plug.Conn.get_req_header(conn, "add-padding") == ["true"]

        Req.Test.text(conn, "#{@other_suffix}:9\r\n#{@suffix}:12345\r\n")
      end)

      assert PwnedPasswords.check_password("password") == {:ok, 12_345}
      assert PwnedPasswords.password_compromised?("password")
    end

    test "a matching padding entry does not indicate a breach" do
      Req.Test.stub(Http, &Req.Test.text(&1, "#{@suffix}:0\r\n#{@other_suffix}:7\r\n"))

      assert PwnedPasswords.check_password("password") == {:ok, 0}
      refute PwnedPasswords.password_compromised?("password")
    end

    test "returns zero when the suffix is absent" do
      Req.Test.stub(Http, &Req.Test.text(&1, "#{@other_suffix}:42\r\n"))

      assert PwnedPasswords.check_password("password") == {:ok, 0}
      refute PwnedPasswords.password_compromised?("password")
    end

    test "returns zero when the matching count cannot be parsed" do
      Req.Test.stub(Http, &Req.Test.text(&1, "#{@suffix}:invalid\r\n"))

      assert PwnedPasswords.check_password("password") == {:ok, 0}
      refute PwnedPasswords.password_compromised?("password")
    end

    test "ignores a matching suffix in an HTTP error response" do
      Req.Test.stub(Http, &Plug.Conn.send_resp(&1, 403, "#{@suffix}:1\r\n"))

      assert PwnedPasswords.check_password("password") == :error
      refute PwnedPasswords.password_compromised?("password")
    end

    test "reports transport failures without flagging the password" do
      Req.Test.stub(Http, &Req.Test.transport_error(&1, :nxdomain))

      assert PwnedPasswords.check_password("password") == :error
      refute PwnedPasswords.password_compromised?("password")
    end
  end
end
