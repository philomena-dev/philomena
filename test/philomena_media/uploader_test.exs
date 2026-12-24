defmodule PhilomenaMedia.UploaderTest do
  use ExUnit.Case, async: true

  import Philomena.ImagesFixtures, only: [media_png_upload: 0, png_upload_sha512: 0]

  alias PhilomenaMedia.Uploader

  test "generated files keep their supplied relative key" do
    assert Uploader.upload_changes("file", "generated/data.bin") == %{
             "file" => "generated/data.bin"
           }
  end

  test "analysis returns a new relative key and prefixed metadata without the local path" do
    upload = media_png_upload()
    size = File.stat!(upload.path).size
    hash = png_upload_sha512()

    {key, metadata} = Map.pop!(Uploader.analyze_changes("avatar", upload), "avatar")
    assert Path.type(key) == :relative
    assert Path.extname(key) == ".png"
    assert key != upload.filename

    assert metadata == %{
             "avatar_name" => upload.filename,
             "avatar_width" => 1,
             "avatar_height" => 1,
             "avatar_size" => size,
             "avatar_orig_size" => size,
             "avatar_format" => "png",
             "avatar_mime_type" => "image/png",
             # mediastat reports one frame at 25 fps for this still PNG.
             "avatar_duration" => 0.04,
             "avatar_aspect_ratio" => 1.0,
             "avatar_orig_sha512_hash" => hash,
             "avatar_sha512_hash" => hash,
             "avatar_is_animated" => false
           }
  end

  test "missing and unsupported uploads clear the key so a previous file cannot pass validation" do
    assert Uploader.analyze_changes("avatar", nil) == %{"avatar" => nil}

    upload = media_png_upload()
    File.write!(upload.path, "plain text")

    assert Uploader.analyze_changes("avatar", upload) == %{
             "avatar" => nil,
             "avatar_mime_type" => "text/plain"
           }
  end
end
