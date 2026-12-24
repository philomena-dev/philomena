defmodule Philomena.Workers.IndexJobTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.ImagesFixtures

  alias Philomena.Images.Image
  alias Philomena.Workers.IndexJob
  alias PhilomenaQuery.Search

  setup do
    Search.clear_index!(Image)
    :ok
  end

  test "the index worker indexes matching records" do
    image = image_fixture()

    assert :ok =
             IndexJob.perform(%Oban.Job{
               args: %{"module" => "Images", "column" => "id", "condition" => [image.id]}
             })

    :ok = Search.refresh_index!(Image)

    hits = Search.search(Image, %{query: %{match_all: %{}}})["hits"]["hits"]
    assert Enum.any?(hits, &(&1["_id"] == to_string(image.id)))
  end
end
