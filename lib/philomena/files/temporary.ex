defmodule Philomena.Files.Temporary do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "file_temporaries" do
    field :storage_key, :string
    field :state, :string, default: "orphan"

    timestamps(inserted_at: :created_at, updated_at: false)
  end

  @doc false
  def changeset(temporary, attrs) do
    temporary
    |> cast(attrs, [:storage_key])
    |> validate_required([:storage_key])
    |> unique_constraint(:storage_key)
  end

  @doc false
  def attach_changeset(temporary) do
    change(temporary, state: "attached")
  end
end
