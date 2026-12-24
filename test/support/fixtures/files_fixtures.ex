defmodule Philomena.FilesFixtures do
  @moduledoc """
  Test helpers for staged uploads.
  """

  alias Philomena.Files
  alias Philomena.Repo

  def temporary_fixture(key \\ "test/#{Ecto.UUID.generate()}.png") do
    %Files.Temporary{}
    |> Files.Temporary.changeset(%{storage_key: key})
    |> Repo.insert!()
  end
end
