defmodule Philomena.Autocomplete do
  @moduledoc """
  Access to the pregenerated autocomplete binary stored on the CDN.

  Browsers download the opaque binary and search it locally, avoiding a server
  round trip for each suggestion. Generation is an operational service used by
  the release task.
  """

  import Ecto.Query, warn: false

  alias Philomena.Autocomplete.{Autocomplete, Generator}
  alias Philomena.Repo

  alias Philomena.Autocomplete.Autocomplete
  alias Philomena.Autocomplete.Generator
  alias Philomena.Autocomplete.Uploader

  # Writing to the temporary file does not allow traversal
  # sobelow_skip ["Traversal.FileModule"]
  defp generate_autocomplete! do
    content = Generator.generate()
    file = Briefly.create!()
    :ok = File.write!(file, content)

    changeset = Uploader.prepare_upload(%Autocomplete{}, file)
    {:ok, autocomplete} = Ecto.Changeset.apply_action(changeset, :create)

    # Upload first, then write the row, so missing file isn't observed
    Uploader.persist_upload(autocomplete)
    Repo.insert!(autocomplete)

    :ok
  end

  defp prune_autocomplete! do
    ids =
      Autocomplete
      |> where([ac], ac.created_at < ago(1, "week"))
      |> Repo.all()
      |> Enum.map(fn autocomplete ->
        autocomplete
        |> Autocomplete.prune_changeset()
        |> Ecto.Changeset.apply_changes()
        |> Uploader.unpersist_upload()

        autocomplete.id
      end)

    {_count, nil} =
      Autocomplete
      |> where([ac], ac.id in ^ids)
      |> Repo.delete_all()

    :ok
  end

  @doc """
  Gets the current local autocompletion information.

  Returns nil if the binary is not currently generated.

  ## Examples

      iex> get_autocomplete()
      nil

      iex> get_autocomplete()
      %Autocomplete{}

  """
  @spec get_autocomplete() :: Autocomplete.t() | nil
  def get_autocomplete do
    Autocomplete
    |> order_by(desc: :created_at)
    |> limit(1)
    |> Repo.one()
  end

  @doc """
  Creates a new local autocompletion binary and prunes existing binaries.

  ## Examples

      iex> generate_and_prune_autocomplete!()
      :ok

  """
  @spec generate_and_prune_autocomplete!() :: :ok
  def generate_and_prune_autocomplete! do
    generate_autocomplete!()
    prune_autocomplete!()
  end
end
