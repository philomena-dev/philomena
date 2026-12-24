defmodule PhilomenaMedia.Uploader do
  @moduledoc """
  Upload and analysis logic for files.

  To receive file attachments, the target schema must be modified to add at least the
  following field, assuming the name of the field to write to the database is `foo`:

      field :foo, :string

  The schema should also define a changeset function which casts the file parameters. This may be
  the default changeset function, or a function specialized to accept only the file parameters. A
  minimal schema must cast at least the following to successfully persist files to storage:

      def foo_changeset(schema, attrs) do
        cast(schema, attrs, [:foo, :foo_mime_type])
      end

  """

  alias PhilomenaMedia.Analyzers
  alias PhilomenaMedia.Filename
  alias PhilomenaMedia.Sha512
  alias PhilomenaMedia.Upload

  @doc """
  Prepares a map of changes which configure the given key for persistence to the storage layer.

  The relative storage key (unprefixed location to write the persisted file) is set by the
  assignment to the schema's `field_name`, and passed with the `field_name`.

  This function is used to handle direct file uploads without validation for generated files.
  Use `analyze_changes/2` for handling user-controlled media uploads.

  ## Examples

      iex> upload_changes("image", "2024/1/1/0bce8eea-17e0-11ef-b7d4-0242ac120006.png")
      %{"image" => "2024/1/1/0bce8eea-17e0-11ef-b7d4-0242ac120006.png"}

  """
  @spec upload_changes(String.t(), String.t() | nil) :: map()
  def upload_changes(field_name, relative_storage_key) when is_binary(field_name) do
    %{field_name => relative_storage_key}
  end

  @doc """
  Performs analysis of the specified `m:PhilomenaMedia.Upload`, and prepares a map of changes
  which configure the given key for persistence to the storage layer.

  The file name which will be written to is set by the assignment to the schema's `field_name`,
  and the below attributes are prefixed by the `field_name`.

  Assuming the file is successfully parsed, this will generate a map with the following keys:

  * `name` (String) - the name of the file
  * `width` (integer) - the width of the file
  * `height` (integer) - the height of the file
  * `size` (integer) - the size of the file, in bytes
  * `orig_size` (integer) - the size of the file, in bytes
  * `format` (String) - the file extension, one of `~w(gif jpg png svg webm)`, determined by reading the file
  * `mime_type` (String) - the file's sniffed MIME type, determined by reading the file
  * `duration` (float) - the duration of the media file
  * `aspect_ratio` (float) - width divided by height
  * `orig_sha512_hash` (String) - the SHA-512 hash of the file
  * `sha512_hash` (String) - the SHA-512 hash of the file
  * `is_animated` (boolean) - whether the file contains animation

  You may design your changeset to accept any of these. Here is an example which accepts all of them:

      def foo_changeset(schema, attrs)
        cast(schema, attrs, [
          :foo,
          :foo_name,
          :foo_width,
          :foo_height,
          :foo_size,
          :foo_orig_size,
          :foo_format,
          :foo_mime_type,
          :foo_duration,
          :foo_aspect_ratio,
          :foo_orig_sha512_hash,
          :foo_sha512_hash,
          :foo_is_animated,
        ])
      end

  Attributes are prefixed, so assuming a `field_name` of `"foo"`, this would result in `"foo_name"`,
  `"foo_width"`, ... etc.

  Validations on the uploaded media are recommended in your changeset. For example,
  `m:Philomena.Adverts.Advert` performs validations on MIME type and width of its field, named
  `image`:

      def image_changeset(advert, attrs) do
        advert
        |> cast(attrs, [
          :image,
          :image_mime_type,
          :image_size,
          :image_width,
          :image_height
        ])
        |> validate_required([:image])
        |> validate_inclusion(:image_mime_type, ["image/png", "image/jpeg", "image/gif"])
        |> validate_inclusion(:image_width, 699..729)
      end

  The relative storage key is calculated using the current date, a UUID, and the computed
  file extension name. A file uploaded may therefore be given a key such as
  `2024/1/1/0bce8eea-17e0-11ef-b7d4-0242ac120006.png`.

  See `PhilomenaMedia.Filename.build/1` for the actual construction.

  ## Examples

      iex> analyze_changes("avatar", %Upload{})
      %{
        "avatar" => "2024/1/1/0bce8eea-17e0-11ef-b7d4-0242ac120006.png",
        "avatar_name" => "image.png",
        "avatar_width" => 100,
        "avatar_height" => 100,
        "avatar_size" => 1048576,
        "avatar_orig_size" => 1048576,
        "avatar_format" => "png",
        "avatar_mime_type" => "image/png",
        "avatar_duration" => 0.25,
        "avatar_aspect_ratio" => 1.7777777777777777,
        "avatar_orig_sha512_hash" => sha512,
        "avatar_sha512_hash" => sha512,
        "avatar_is_animated" => false
      }

  """
  @spec analyze_changes(String.t(), Upload.t() | nil) :: map()
  def analyze_changes(field_name, upload) when is_binary(field_name) do
    with {:ok, analysis} <- Analyzers.analyze_upload(upload),
         analysis <- extra_attributes(analysis, upload) do
      attributes =
        %{
          "name" => analysis.name,
          "width" => analysis.width,
          "height" => analysis.height,
          "size" => analysis.size,
          "orig_size" => analysis.size,
          "format" => analysis.extension,
          "mime_type" => analysis.mime_type,
          "duration" => analysis.duration,
          "aspect_ratio" => analysis.aspect_ratio,
          "orig_sha512_hash" => analysis.sha512,
          "sha512_hash" => analysis.sha512,
          "is_animated" => analysis.animated?
        }
        |> prefix_attributes(field_name)

      field_name
      |> upload_changes(analysis.storage_key)
      |> Map.merge(attributes)
    else
      {:unsupported_mime, mime} ->
        field_name
        |> upload_changes(nil)
        |> Map.put("#{field_name}_mime_type", mime)

      _error ->
        upload_changes(field_name, nil)
    end
  end

  defp extra_attributes(analysis, %Upload{path: path, filename: filename}) do
    {width, height} = analysis.dimensions
    aspect_ratio = aspect_ratio(width, height)

    stat = File.stat!(path)
    sha512 = Sha512.file(path)
    storage_key = Filename.build(analysis.extension)

    analysis
    |> Map.put(:size, stat.size)
    |> Map.put(:name, filename)
    |> Map.put(:width, width)
    |> Map.put(:height, height)
    |> Map.put(:sha512, sha512)
    |> Map.put(:storage_key, storage_key)
    |> Map.put(:aspect_ratio, aspect_ratio)
  end

  defp aspect_ratio(_, 0), do: 0.0
  defp aspect_ratio(w, h), do: w / h

  defp prefix_attributes(map, prefix),
    do: Map.new(map, fn {key, value} -> {"#{prefix}_#{key}", value} end)
end
