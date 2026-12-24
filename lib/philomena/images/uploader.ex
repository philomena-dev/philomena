defmodule Philomena.Images.Uploader do
  @moduledoc """
  Upload and processing callback logic for Images.
  """

  alias Philomena.Images.Thumbnailer
  alias Philomena.Images.Image
  alias PhilomenaMedia.Uploader

  def analyze_upload(image, upload) do
    Uploader.analyze_upload(image, "image", upload, &Image.image_changeset/2)
  end

  def persist_upload(image) do
    file = {image.uploaded_image, image.image_mime_type}
    Thumbnailer.upload_file(image, file, "full.#{image.image_format}")
  end
end
