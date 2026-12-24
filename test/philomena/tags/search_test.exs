defmodule Philomena.Tags.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures

  alias Philomena.Tags
  alias Philomena.Tags.QueryForm
  alias Philomena.Tags.Tag
  alias Philomena.Tags.TagPage
  alias Philomena.Images.Image
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  @pagination %{page_number: 1, page_size: 25}

  setup do
    Search.clear_index!(Tag)
    Search.clear_index!(Image)
    :ok
  end

  describe "autocomplete_tags/2" do
    test "prefix-matches tags and uses current PostgreSQL counts for ranking" do
      lower =
        tag_fixture(name: "autocomplete lower")
        |> Ecto.Changeset.change(images_count: 4)
        |> Repo.update!()

      higher =
        tag_fixture(name: "autocomplete higher")
        |> Ecto.Changeset.change(images_count: 12)
        |> Repo.update!()

      zero = tag_fixture(name: "autocomplete zero")
      SearchHelpers.reindex_all!(Tag)

      assert [first, second] = Tags.autocomplete_tags("autocomplete", 2)
      assert {first.canonical, first.images} == {higher.name, 12}
      assert {second.canonical, second.images} == {lower.name, 4}
      refute Enum.any?([first, second], &(&1.canonical == zero.name))
    end

    test "identifies aliases and reports their canonical tag data" do
      canonical =
        tag_fixture(name: "suggestion target")
        |> Ecto.Changeset.change(images_count: 8)
        |> Repo.update!()

      alias_tag =
        tag_fixture(name: "suggestion alias")
        |> Ecto.Changeset.change(aliased_tag_id: canonical.id)
        |> Repo.update!()

      SearchHelpers.reindex_all!(Tag)

      assert [suggestion] = Tags.autocomplete_tags("suggestion alias", 1)
      assert suggestion.alias == alias_tag.name
      assert suggestion.canonical == canonical.name
      assert suggestion.images == 8
    end
  end

  describe "quick_tag_table/0" do
    test "computes quick-tag data and caches it until refreshed" do
      on_exit(fn -> :persistent_term.erase({Philomena.Tags.QuickTagTable, :table}) end)

      safe = tag_fixture(name: "safe")
      SearchHelpers.reindex_all!(Tag)

      table = Tags.refresh_quick_tag_table()
      assert table.tags["safe"].id == safe.id
      assert Ecto.assoc_loaded?(table.tags["safe"].implied_tags)

      safe
      |> Ecto.Changeset.change(short_description: "changed after caching")
      |> Repo.update!()

      assert Tags.quick_tag_table().tags["safe"].short_description == ""

      assert Tags.refresh_quick_tag_table().tags["safe"].short_description ==
               "changed after caching"
    end
  end

  describe "query_tags/3" do
    test "finds an indexed tag by a wildcard query, carrying the default preloads" do
      tag = tag_fixture()
      SearchHelpers.reindex_all!(Tag)

      assert {:ok, tags, %Ecto.Changeset{data: %QueryForm{query: "*"}}} =
               Tags.query_tags(actor(), %{"query" => "*"}, @pagination)

      assert %Tag{} = found = Enum.find(tags, &(&1.id == tag.id))
      assert Ecto.assoc_loaded?(found.aliases)
      assert Ecto.assoc_loaded?(found.dnp_entries)
    end

    test "a missing query compiles to match-none, returning an empty page" do
      tag_fixture()
      SearchHelpers.reindex_all!(Tag)

      assert {:ok, tags, %Ecto.Changeset{data: %QueryForm{query: nil}}} =
               Tags.query_tags(actor(), %{"query" => nil}, @pagination)

      assert Enum.empty?(tags)
    end

    test "the caller owns pagination and results always carry representation preloads" do
      tag = tag_fixture()
      SearchHelpers.reindex_all!(Tag)

      pagination = %{@pagination | page_size: 250}

      assert {:ok, tags, %Ecto.Changeset{}} =
               Tags.query_tags(actor(), %{"query" => "*"}, pagination)

      assert tags.page_size == 250
      assert %Tag{} = found = Enum.find(tags, &(&1.id == tag.id))
      assert Ecto.assoc_loaded?(found.aliases)
    end
  end

  describe "show_tag_page/2" do
    test "assembles the page for a real tag, carrying its tagged image" do
      created_at = DateTime.utc_now() |> DateTime.add(-3600) |> DateTime.truncate(:second)
      image = image_fixture(tags: "safe", created_at: created_at)
      tag = Repo.get_by!(Tag, name: "safe")
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %TagPage{} = page} =
               Tags.show_tag_page(actor(), image_search_scope(), tag.slug)

      assert page.tag.id == tag.id
      assert image.id in Enum.map(page.images, & &1.id)
      assert is_list(page.interactions)
      # A tag whose name compiles back to itself is used verbatim.
      assert page.search_query == "safe"
    end
  end

  describe "cleanup!/0" do
    test "removes empty tag changes and preserves changes with remaining tags" do
      empty = tag_fixture()
      kept = tag_fixture(category: "general")
      image = image_fixture()
      attribution = actor()

      empty_change =
        Repo.insert!(%Philomena.TagChanges.TagChange{
          image_id: image.id,
          ip: attribution.ip,
          fingerprint: attribution.fingerprint
        })

      shared_change =
        Repo.insert!(%Philomena.TagChanges.TagChange{
          image_id: image.id,
          ip: attribution.ip,
          fingerprint: attribution.fingerprint
        })

      Repo.insert_all(Philomena.TagChanges.TagChangeTag, [
        %{tag_change_id: empty_change.id, tag_id: empty.id, added: true},
        %{tag_change_id: shared_change.id, tag_id: empty.id, added: false},
        %{tag_change_id: shared_change.id, tag_id: kept.id, added: true}
      ])

      assert Tags.cleanup!() == [empty.id]

      refute Repo.get(Philomena.TagChanges.TagChange, empty_change.id)
      assert Repo.get(Philomena.TagChanges.TagChange, shared_change.id)
      assert [%{tag_id: tag_id}] = Repo.all(Philomena.TagChanges.TagChangeTag)
      assert tag_id == kept.id
      assert Tags.cleanup!() == []
    end

    test "deletes eligible tags once, returns their ids, and preserves meaningful tags" do
      empty = tag_fixture(name: "cleanup empty")

      kept =
        tag_fixture(name: "cleanup described")
        |> Ecto.Changeset.change(description: "Still useful")
        |> Repo.update!()

      assert [empty_id] = Tags.cleanup!()
      assert empty_id == empty.id
      refute Repo.get(Tag, empty.id)
      assert Repo.get(Tag, kept.id)
    end
  end
end
