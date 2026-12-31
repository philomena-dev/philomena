defmodule Philomena.DuplicateReports.SearchQuery do
  use Ecto.Schema
  import Ecto.Changeset

  embedded_schema do
    field :distance, :float, default: 0.25
    field :limit, :integer, default: 10

    field :image_width, :integer
    field :image_height, :integer
    field :image_format, :string
    field :image_duration, :float
    field :image_mime_type, :string
    field :image_is_animated, :boolean
    field :image_aspect_ratio, :float
  end

  @doc false
  def changeset(search_query, attrs \\ %{}) do
    search_query
    |> cast(attrs, [:distance, :limit])
    |> validate_number(:distance, greater_than_or_equal_to: 0, less_than_or_equal_to: 1)
    |> validate_number(:limit, greater_than_or_equal_to: 1, less_than_or_equal_to: 50)
  end

  @doc false
  def image_changeset(search_query, _upload, {:ok, analysis}) do
    attrs = PhilomenaMedia.Ecto.analysis_attrs(:image, analysis)

    search_query
    |> cast(attrs, [
      :image_width,
      :image_height,
      :image_format,
      :image_duration,
      :image_mime_type,
      :image_is_animated,
      :image_aspect_ratio
    ])
    |> validate_required([
      :image_width,
      :image_height,
      :image_format,
      :image_duration,
      :image_mime_type,
      :image_is_animated,
      :image_aspect_ratio
    ])
    |> validate_number(:image_width, greater_than: 0)
    |> validate_number(:image_height, greater_than: 0)
    |> validate_inclusion(
      :image_mime_type,
      ~W(image/gif image/jpeg image/png image/svg+xml video/webm),
      message: "(#{attrs["image_mime_type"]}) is invalid"
    )
  end

  def image_changeset(search_query, _upload, {:unsupported_mime, mime}) do
    search_query
    |> change()
    |> add_error(:image, "was not a recognized format (#{mime})")
  end

  def image_changeset(search_query, upload, _analysis) do
    if upload do
      processing_error(search_query)
    else
      add_error(change(search_query), :image, "can't be blank")
    end
  end

  @doc false
  def processing_error(search_query) do
    search_query
    |> change()
    |> add_error(:image, "could not be processed")
  end
end
