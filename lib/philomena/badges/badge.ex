defmodule Philomena.Badges.Badge do
  use Ecto.Schema
  import Ecto.Changeset

  import PhilomenaMedia.Ecto

  @type t :: %__MODULE__{}

  schema "badges" do
    field :title, :string
    field :description, :string, default: ""
    field :image, :string
    field :disable_award, :boolean, default: false
    field :priority, :boolean, default: false

    field :image_mime_type, :string, virtual: true

    timestamps(inserted_at: :created_at, type: :utc_datetime)
  end

  @doc false
  def changeset(badge, attrs \\ %{}) do
    badge
    |> cast(attrs, [:title, :description, :disable_award, :priority])
    |> validate_required([:title])
    |> validate_length(:description, max: 1000, count: :bytes)
  end

  @doc false
  def image_changeset(badge, _upload, {:ok, analysis}) do
    attrs =
      %{}
      |> analysis_attrs(:image, analysis)
      |> storage_attrs(:image, analysis.extension)

    badge
    |> cast(attrs, ~w(image image_mime_type)a)
    |> validate_required(~w(image image_mime_type)a)
    |> validate_inclusion(:image_mime_type, ["image/svg+xml"])
  end

  def image_changeset(badge, upload, _error) do
    if upload do
      add_error(change(badge), :image, "could not be processed")
    else
      add_error(change(badge), :image, "can't be blank")
    end
  end
end
