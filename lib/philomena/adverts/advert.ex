defmodule Philomena.Adverts.Advert do
  use Ecto.Schema
  import Ecto.Changeset

  import PhilomenaMedia.Ecto

  @type t :: %__MODULE__{}

  schema "adverts" do
    field :image, :string
    field :link, :string
    field :title, :string
    field :clicks, :integer, default: 0
    field :impressions, :integer, default: 0
    field :live, :boolean, default: false
    field :start_date, PhilomenaQuery.Ecto.RelativeDate
    field :finish_date, PhilomenaQuery.Ecto.RelativeDate
    field :restrictions, :string
    field :notes, :string, default: ""

    field :image_mime_type, :string, virtual: true
    field :image_size, :integer, virtual: true
    field :image_width, :integer, virtual: true
    field :image_height, :integer, virtual: true

    timestamps(inserted_at: :created_at, type: :utc_datetime)
  end

  @doc false
  def changeset(advert, attrs \\ %{}) do
    advert
    |> cast(attrs, [:title, :link, :start_date, :finish_date, :live, :restrictions, :notes])
    |> validate_required([:title, :link, :start_date, :finish_date])
    |> validate_inclusion(:restrictions, ["none", "nsfw", "sfw"])
  end

  @doc false
  def image_changeset(advert, upload, {:ok, analysis}) do
    attrs =
      %{}
      |> upload_attrs(:image, upload)
      |> analysis_attrs(:image, analysis)
      |> storage_attrs(:image, analysis.extension)

    advert
    |> cast(attrs, ~w(image image_mime_type image_size image_width image_height)a)
    |> validate_required(~w(image image_mime_type image_size image_width image_height)a)
    |> validate_inclusion(:image_mime_type, ~w(image/png image/jpeg image/gif))
    |> validate_inclusion(:image_width, 699..729)
    |> validate_inclusion(:image_height, 79..91)
    |> validate_inclusion(:image_size, 0..1_048_576)
  end

  def image_changeset(advert, upload, _error) do
    if upload do
      add_error(change(advert), :image, "could not be processed")
    else
      add_error(change(advert), :image, "can't be blank")
    end
  end
end
