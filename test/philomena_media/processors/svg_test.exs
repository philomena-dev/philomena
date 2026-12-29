defmodule PhilomenaMedia.Processors.SvgTest do
  use ExUnit.Case, async: true

  alias PhilomenaMedia.Analyzers
  alias PhilomenaMedia.Processors.Svg

  @fixture Path.absname("test/support/fixtures/files/badge-test.svg")

  test "previews and thumbnails carry the rendered PNG type" do
    {:ok, analysis} = Analyzers.analyze_path(@fixture)
    edits = Svg.process(analysis, @fixture, thumb: {16, 16})

    assert [
             {:copy, {_, "image/png"}, "thumb.png"},
             {:copy, {_, "image/png"}, "full.png"},
             {:copy, {_, "image/png"}, "rendered.png"}
           ] = edits[:thumbnails]
  end
end
