defmodule Philomena.AutocompleteFixtures do
  @moduledoc """
  Test helpers for the `Philomena.Autocomplete` context.
  """

  alias Philomena.Autocomplete.Autocomplete
  alias Philomena.Repo

  @doc """
  Inserts an autocomplete row with a storage key without uploading a file.
  """
  def autocomplete_fixture(file, created_at \\ DateTime.utc_now(:second)) do
    Repo.insert!(%Autocomplete{created_at: created_at, file: file})
  end
end
