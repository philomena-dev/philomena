defmodule PhilomenaMedia.Ecto do
  @moduledoc """
  Translation layer from media file metadata to Ecto persistence.

  You may design your changeset to accept any attribute generated here.
  Validations on the uploaded media are recommended in your changeset. For example,
  `m:Philomena.Adverts.Advert` performs validations on MIME type and width of its field, named
  `image`:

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

  """

  alias PhilomenaMedia.Analyzers.Result
  alias PhilomenaMedia.Filename
  alias PhilomenaMedia.Sha512
  alias PhilomenaMedia.Upload

  @doc """
  Prepares a parameter map with a generated filename for persistence to the
  storage layer.

  The filename is built as in `PhilomenaMedia.Filename.build/1`.

  ## Examples

      iex> storage_attrs(:image, "png")
      %{"image" => "2024/1/1/0bce8eea-17e0-11ef-b7d4-0242ac120006.png"}

  """
  @spec storage_attrs(map(), atom(), String.t()) :: map()
  def storage_attrs(attrs \\ %{}, field_name, extension)
      when is_map(attrs) and is_atom(field_name) and is_binary(extension) do
    Map.put(attrs, to_string(field_name), Filename.build(extension))
  end

  @doc """
  Prepares a parameter map with properties about the given upload for
  persistence to the storage layer.

  This will generate a map with the following keys, prefixed with `field_name`:

  * `name` (String) - the name of the file
  * `size` (integer) - the size of the file, in bytes
  * `orig_size` (integer) - the size of the file, in bytes

  ## Examples

      iex> upload_attrs(:image, %Upload{})
      %{
        "image_name" => "image.png",
        "image_size" => 1_048_576,
        "image_orig_size" => 1_048_576
      }

  """
  @spec upload_attrs(map(), atom(), Upload.t()) :: map()
  def upload_attrs(attrs \\ %{}, field_name, %Upload{path: path, filename: filename})
      when is_map(attrs) and is_atom(field_name) do
    stat = File.stat!(path)

    merge_prefixed(attrs, field_name, %{
      name: filename,
      size: stat.size,
      orig_size: stat.size
    })
  end

  @doc """
  Prepares a parameter map with the SHA2-512 checksum for the given upload for
  persistence to the storage layer.

  This will generate a map with the following keys, prefixed with `field_name`:

  * `sha512_hash` (String) - the SHA-512 hash of the file
  * `orig_sha512_hash` (String) - the SHA-512 hash of the file

  ## Examples

      iex> upload_attrs(:image, %Upload{})
      %{
        "image_sha512_hash" => "1669eea4c539d1c5" <> ...,
        "image_orig_sha512_hash" => "1669eea4c539d1c5" <> ...
      }

  """
  @spec checksum_attrs(map(), atom(), Upload.t()) :: map()
  def checksum_attrs(attrs \\ %{}, field_name, %Upload{path: path})
      when is_map(attrs) and is_atom(field_name) do
    sha512 = Sha512.file(path)

    merge_prefixed(attrs, field_name, %{
      sha512_hash: sha512,
      orig_sha512_hash: sha512
    })
  end

  @doc """
  Prepares a parameter map with fields from the given analysis result for
  persistence to the storage layer.

  This will generate a map with the following keys, prefixed with `field_name`:

  * `width` (integer) - the width of the file
  * `height` (integer) - the height of the file
  * `format` (String) - the file extension, determined by reading the file
  * `mime_type` (String) - the file's MIME type, determined by reading the file
  * `duration` (float) - the duration of the media file
  * `aspect_ratio` (float) - width divided by height
  * `is_animated` (boolean) - whether the file contains animation

  ## Examples

      iex> analysis_attrs(:avatar, %Result{})
      %{
        "avatar_width" => 100,
        "avatar_height" => 100,
        "avatar_format" => "png",
        "avatar_mime_type" => "image/png",
        "avatar_duration" => 0.04,
        "avatar_aspect_ratio" => 1.0,
        "avatar_is_animated" => false
      }

  """
  @spec analysis_attrs(map(), atom(), Result.t()) :: map()
  def analysis_attrs(attrs \\ %{}, field_name, %Result{} = analysis)
      when is_map(attrs) and is_atom(field_name) do
    {width, height} = analysis.dimensions
    aspect_ratio = aspect_ratio(width, height)

    merge_prefixed(attrs, field_name, %{
      width: width,
      height: height,
      aspect_ratio: aspect_ratio,
      format: analysis.extension,
      duration: analysis.duration,
      mime_type: analysis.mime_type,
      is_animated: analysis.animated?
    })
  end

  defp aspect_ratio(_, 0), do: 0.0
  defp aspect_ratio(w, h), do: w / h

  defp merge_prefixed(attrs, prefix, map) do
    Enum.reduce(map, attrs, fn {key, value}, attrs ->
      Map.put(attrs, "#{prefix}_#{key}", value)
    end)
  end
end
