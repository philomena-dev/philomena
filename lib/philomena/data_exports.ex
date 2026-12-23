defmodule Philomena.DataExports do
  @moduledoc """
  Personal data archives for signed-in users.
  """

  alias Philomena.Attribution.Actor
  alias Philomena.DataExports.Aggregator
  alias Philomena.DataExports.ZipGenerator
  alias Philomena.Users.User

  @doc """
  Exports the actor's own account and activity as a ZIP of JSON Lines files.

  Returns `{:error, :not_found}` if the account does not exist.

  The temporary archive belongs to the calling process. Copy or send it before
  that process exits. A file creation or ZIP write failure returns
  `{:error, :write_failed}`.

  ## Examples

      iex> create_export(actor)
      {:ok, "/tmp/briefly-123/export-456.zip"}

      iex> create_export(anonymous_actor)
      {:error, :unauthorized}

  """
  @spec create_export(Actor.t()) ::
          {:ok, Path.t()}
          | {:error, :unauthorized | :not_found | :write_failed}
  def create_export(%Actor{user: nil}), do: {:error, :unauthorized}

  def create_export(%Actor{user: %User{id: id}}) do
    with {:ok, files} <- Aggregator.get_for_user(id),
         {:ok, path} <- Briefly.create(prefix: "export", extname: ".zip"),
         :ok <- ZipGenerator.generate(path, files) do
      {:ok, path}
    else
      {:error, :not_found} ->
        {:error, :not_found}

      _error ->
        {:error, :write_failed}
    end
  end
end
