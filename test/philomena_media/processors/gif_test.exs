defmodule PhilomenaMedia.Processors.GifTest do
  use ExUnit.Case, async: true

  alias PhilomenaMedia.Analyzers
  alias PhilomenaMedia.Processors.Gif
  alias PhilomenaMedia.Remote

  test "labels the optimized GIF and each generated version with its own content type" do
    gif = Briefly.create!(extname: ".gif")

    {_, 0} =
      Remote.cmd("magick", [
        "-size",
        "32x32",
        "-delay",
        "20",
        "xc:red",
        "xc:blue",
        "-loop",
        "0",
        gif
      ])

    {:ok, analysis} = Analyzers.analyze_path(gif)
    edits = Gif.process(analysis, gif, thumb: {16, 16})

    assert [
             {:copy, {_, "image/gif"}, "thumb.gif"},
             {:copy, {_, "video/webm"}, "full.webm"},
             {:copy, {_, "video/mp4"}, "full.mp4"},
             {:copy, {_, "image/png"}, "rendered.png"}
           ] = edits[:thumbnails]

    assert [replace_original: {_, "image/gif"}] = Gif.post_process(analysis, gif)
  end
end
