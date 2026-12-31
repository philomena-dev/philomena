defmodule PhilomenaProxy.PwnedPasswords do
  @moduledoc """
  Interface to the Pwned Passwords API.

  See https://haveibeenpwned.com/Passwords for more information.
  """

  @doc """
  Checks whether a password has appeared in a known data breach.

  The check returns `false` when the `:pwned_passwords` application setting
  is `false`. Network failures are treated as a password that was not found.

  ## Examples

      iex> password_compromised?(:crypto.strong_rand_bytes(16))
      false

      iex> password_compromised?("password")
      true

      iex> password_compromised?(server_error)
      false

  """
  @spec password_compromised?(String.t()) :: boolean()
  def password_compromised?(password) do
    match?({:ok, count} when count > 0, check_password(password))
  end

  @doc """
  Checks how many times a password has appeared in a known data breach.

  The check is stubbed to return 0 when the `:pwned_passwords` application
  setting is `false`.

  ## Examples

      iex> check_password(:crypto.strong_rand_bytes(16))
      {:ok, 0}

      iex> check_password("password")
      {:ok, 999_999}

      iex> check_password(server_error)
      :error

  """
  @spec check_password(String.t()) :: {:ok, integer()} | :error
  def check_password(password) when is_binary(password) do
    if Application.get_env(:philomena, :pwned_passwords) == false do
      {:ok, 0}
    else
      {prefix, suffix} = k_anonymity_hash(password)

      "https://api.pwnedpasswords.com/range/#{prefix}"
      |> PhilomenaProxy.Http.get([{"add-padding", "true"}])
      |> case do
        {:ok, %{body: body, status: 200}} ->
          {:ok, k_anonymity_match_count(suffix, body)}

        _ ->
          :error
      end
    end
  end

  # Pwned Passwords range API is keyed by SHA-1 prefixes
  # sobelow_skip ["Crypto.WeakHash"]
  defp k_anonymity_hash(password) do
    <<prefix::binary-size(5), suffix::binary>> =
      :sha
      |> :crypto.hash(password)
      |> Base.encode16()

    {prefix, suffix}
  end

  defp k_anonymity_match_count(suffix, body) do
    with {pos, length} <- :binary.match(body, suffix <> ":"),
         {count, _rest} <- Integer.parse(binary_slice(body, (pos + length)..-1//1)) do
      count
    else
      _ -> 0
    end
  end
end
