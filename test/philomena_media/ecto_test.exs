defmodule PhilomenaMedia.EctoTest do
  use ExUnit.Case, async: true

  import Philomena.ImagesFixtures, only: [media_png_upload: 0, png_upload_sha512: 0]

  alias PhilomenaMedia.Analyzers
  alias PhilomenaMedia.Ecto

  describe "storage_attrs/3" do
    test "preserves the file extension" do
      assert %{"file" => storage_key} = Ecto.storage_attrs(:file, "bin")
      assert Path.extname(storage_key) == ".bin"
    end
  end

  describe "upload_attrs/3" do
    test "collects the name and size of the upload" do
      upload = media_png_upload()
      size = File.stat!(upload.path).size
      name = upload.filename

      assert %{"file_name" => ^name, "file_size" => ^size, "file_orig_size" => ^size} =
               Ecto.upload_attrs(:file, upload)
    end
  end

  describe "checksum_attrs/3" do
    test "computes the SHA-512 checksum of the upload" do
      upload = media_png_upload()
      sha512 = png_upload_sha512()

      assert %{"upload_sha512_hash" => ^sha512, "upload_orig_sha512_hash" => ^sha512} =
               Ecto.checksum_attrs(:upload, upload)
    end
  end

  describe "analysis_attrs/3" do
    test "collects properties from media analysis" do
      {:ok, analysis} = Analyzers.analyze_upload(media_png_upload())

      metadata = Ecto.analysis_attrs(:avatar, analysis)

      assert metadata == %{
               "avatar_width" => 1,
               "avatar_height" => 1,
               "avatar_aspect_ratio" => 1.0,
               "avatar_format" => "png",
               # mediastat reports one frame at 25 fps for this still PNG.
               "avatar_duration" => 0.04,
               "avatar_mime_type" => "image/png",
               "avatar_is_animated" => false
             }
    end
  end
end
