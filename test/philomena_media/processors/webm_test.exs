defmodule PhilomenaMedia.Processors.WebmTest do
  use ExUnit.Case, async: true

  alias PhilomenaMedia.Analyzers
  alias PhilomenaMedia.Processors.Webm
  alias PhilomenaMedia.Remote

  @fixture Path.absname("test/support/fixtures/files/upload-test.png")

  test "labels the stripped WebM and each generated version with its own content type" do
    webm = Briefly.create!(extname: ".webm")

    {_, 0} =
      Remote.cmd("ffmpeg", [
        "-y",
        "-loop",
        "1",
        "-i",
        @fixture,
        "-t",
        "0.4",
        "-s",
        "32x32",
        "-c:v",
        "libvpx",
        "-pix_fmt",
        "yuv420p",
        webm
      ])

    {:ok, analysis} = Analyzers.analyze_path(webm)
    edits = Webm.process(analysis, webm, thumb: {16, 16})

    assert {_, "video/webm"} = edits[:replace_original]

    assert [
             {:copy, {_, "video/webm"}, "thumb.webm"},
             {:copy, {_, "video/mp4"}, "thumb.mp4"},
             {:copy, {_, "image/gif"}, "thumb.gif"},
             {:copy, {_, "video/mp4"}, "full.mp4"},
             {:copy, {_, "image/png"}, "rendered.png"}
           ] = edits[:thumbnails]
  end
end
