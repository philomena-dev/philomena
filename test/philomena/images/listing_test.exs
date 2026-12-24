defmodule Philomena.Images.ListingTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.ImagesFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Tags.Tag
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  setup do
    Search.clear_index!(Image)
    :ok
  end

  defp minutes_ago(minutes) do
    DateTime.utc_now()
    |> DateTime.add(-minutes * 60, :second)
    |> DateTime.truncate(:second)
  end

  describe "list_images/1" do
    test "a visible older image appears for an anonymous scope, with tags preloaded" do
      image = image_fixture(created_at: minutes_ago(4))
      SearchHelpers.reindex_all!(Image)

      page = Images.list_images(actor(), image_search_scope())

      assert %Scrivener.Page{} = page
      ids = Enum.map(page.entries, & &1.id)
      assert image.id in ids

      entry = Enum.find(page.entries, &(&1.id == image.id))
      assert Ecto.assoc_loaded?(entry.tags)
    end

    test "a recent image is held back by the front-page upload delay" do
      image = image_fixture(created_at: minutes_ago(1))
      SearchHelpers.reindex_all!(Image)

      page = Images.list_images(actor(), image_search_scope())

      refute image.id in Enum.map(page.entries, & &1.id)
    end
  end

  describe "query_images/1" do
    test "a wildcard query returns the record page and an empty sidebar tag list" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{images: page, tags: []}} =
               Images.query_images(actor(), image_search_scope(params: %{"q" => "*"}))

      assert %Scrivener.Page{} = page
      assert image.id in Enum.map(page.entries, & &1.id)
    end

    test "a single-tag query returns the raw Tag record it names in the sidebar list" do
      _image = image_fixture(tags: "safe")
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{tags: tags}} =
               Images.query_images(actor(), image_search_scope(params: %{"q" => "safe"}))

      assert [%Tag{} = tag] = tags
      assert tag.name == "safe"
      assert is_integer(tag.id)
    end

    # A custom sort field (anything under "sf" other than id/first_seen_at)
    # needs its sort cursor, so the page is loaded with hits and each entry is
    # a {record, hit} tuple.
    test "a custom sort field pairs each entry with its raw hit" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{images: page}} =
               Images.query_images(
                 actor(),
                 image_search_scope(params: %{"q" => "*", "sf" => "score"})
               )

      assert Enum.all?(page.entries, &match?({%Image{}, hit} when is_map(hit), &1))
      assert {%Image{id: id}, _hit} = Enum.find(page.entries, &(elem(&1, 0).id == image.id))
      assert id == image.id
    end

    test "the default sort returns plain records" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{images: page}} =
               Images.query_images(actor(), image_search_scope(params: %{"q" => "*"}))

      assert Enum.all?(page.entries, &match?(%Image{}, &1))
      assert image.id in Enum.map(page.entries, & &1.id)
    end

    test "sf=id returns plain records" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{images: page}} =
               Images.query_images(
                 actor(),
                 image_search_scope(params: %{"q" => "*", "sf" => "id"})
               )

      assert Enum.all?(page.entries, &match?(%Image{}, &1))
      assert image.id in Enum.map(page.entries, & &1.id)
    end

    test "sf=first_seen_at returns plain records" do
      image = image_fixture()
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %{images: page}} =
               Images.query_images(
                 actor(),
                 image_search_scope(params: %{"q" => "*", "sf" => "first_seen_at"})
               )

      assert Enum.all?(page.entries, &match?(%Image{}, &1))
      assert image.id in Enum.map(page.entries, & &1.id)
    end
  end
end
