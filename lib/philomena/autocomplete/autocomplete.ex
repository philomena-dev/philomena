defmodule Philomena.Autocomplete.Autocomplete do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "autocomplete" do
    field :file, :string
    field :file_mime_type, :string, virtual: true, default: "application/octet-stream"
    timestamps(inserted_at: :created_at, updated_at: false, type: :utc_datetime)
  end

  @doc false
  def file_changeset(autocomplete, filename) do
    autocomplete
    |> change(file: filename)
    |> validate_required([:file])
  end
end
