defmodule Philomena.Autocomplete do
  @moduledoc """
  Access to the pregenerated autocomplete binary stored on the CDN.

  Browsers download the opaque binary and search it locally, avoiding a server
  round trip for each suggestion. Generation is an operational service used by
  the release task.
  """

  import Ecto.Query, warn: false

  alias Philomena.Autocomplete.Autocomplete
  alias Philomena.Autocomplete.Generator
  alias Philomena.Files
  alias Philomena.Multi
  alias Philomena.Repo

  alias PhilomenaMedia.Filename
  alias PhilomenaMedia.Upload
  alias PhilomenaMedia.Uploader

  defp autocomplete_file_root do
    Application.get_env(:philomena, :autocomplete_file_root)
  end

  # Writing to the temporary file does not allow traversal
  # sobelow_skip ["Traversal.FileModule"]
  defp generate_autocomplete! do
    content = Generator.generate()
    file = Briefly.create!()
    upload = %Upload{path: file, filename: Filename.build("bin")}

    :ok = File.write!(file, content)

    {:ok, changeset, temporary} =
      %Autocomplete{}
      |> Autocomplete.changeset(Uploader.upload_changes("file", upload.filename))
      |> Files.stage_upload(upload, autocomplete_file_root(), :file, :file_mime_type)

    {:ok, _} =
      Multi.new()
      |> Multi.insert(:autocomplete, changeset)
      |> Files.put_commit_temporary(temporary)
      |> Multi.transact()

    :ok
  end

  defp prune_autocomplete! do
    Autocomplete
    |> where([ac], ac.created_at < ago(1, "week"))
    |> Repo.all()
    |> Enum.each(fn autocomplete ->
      {:ok, _changes} =
        Multi.new()
        |> Multi.delete(:autocomplete, autocomplete)
        |> Files.put_remove_file(:autocomplete, autocomplete_file_root(), :file)
        |> Multi.transact()
    end)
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
