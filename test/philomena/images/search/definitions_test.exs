defmodule Philomena.Images.Search.DefinitionsTest do
  use Philomena.DataCase, async: true

  import Philomena.ImagesFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Images.Search
  alias Philomena.Images.Search.Scope
  alias Philomena.Tags.Tag

  @pagination %{page_number: 1, page_size: 25}

  defp sort do
    Search.scope_sort(image_search_scope())
  end

  describe "search_string/3" do
    test "returns {:ok, {definition, tags}} for a valid query naming no tag" do
      assert {:ok, {definition, tags}} =
               Search.search_string(actor(), image_search_scope(), sort(), "*")

      assert is_map(definition)
      assert tags == []
    end

    test "returns the raw Tag record a single-tag query names" do
      _image = image_fixture(tags: "safe")

      assert {:ok, {_definition, tags}} =
               Search.search_string(actor(), image_search_scope(), sort(), "safe")

      assert [%Tag{} = tag] = tags
      assert tag.name == "safe"
      # The raw schema struct is returned, not a rendered presentation map.
      assert is_integer(tag.id)
    end

    test "returns {:error, msg} for a malformed query" do
      assert {:error, msg} =
               Search.search_string(actor(), image_search_scope(), sort(), "width.gte:abc")

      assert is_binary(msg)
    end
  end

  describe "scope sort parsing" do
    @query %{match_all: %{}}

    defp query(params) do
      scope = image_search_scope(params: params)
      sort = Search.scope_sort(scope)
      {definition, _tags} = Search.query(actor(), scope, sort, @query)
      definition.body
    end

    test "an allowed field sorts by that field and then id" do
      assert %{sort: [%{score: :desc}, %{id: :desc}]} = query(%{sf: "score"})
    end

    test "the sd parameter selects the direction" do
      assert %{sort: [%{score: :asc}, %{id: :asc}]} = query(%{sf: "score", sd: "asc"})
    end

    test "the id field sorts by id alone" do
      assert %{sort: [%{id: :desc}]} = query(%{sf: "id"})
    end

    test "an unknown field falls back to first_seen_at" do
      assert %{sort: [%{first_seen_at: :desc}, %{id: :desc}]} = query(%{sf: "bogus"})
    end

    test "a missing field falls back to first_seen_at" do
      assert %{sort: [%{first_seen_at: :desc}, %{id: :desc}]} = query(%{})
    end

    test "random:seed wraps the query in a seeded function_score" do
      result = query(%{sf: "random:12345"})

      assert %{
               function_score: %{
                 random_score: %{seed: 12_345, field: :id},
                 boost_mode: :replace
               }
             } = result.query.bool.must

      assert result.sort == [%{_score: :desc}, %{id: :desc}]
    end

    test "random:seed is deterministic for a fixed seed" do
      assert query(%{sf: "random:42"}) == query(%{sf: "random:42"})
    end

    test "gallery_id:n produces a nested gallery-position sort" do
      assert %{
               sort: [
                 %{
                   "galleries.position" => %{
                     order: :desc,
                     nested: %{path: :galleries, filter: %{term: %{"galleries.id" => 7}}}
                   }
                 },
                 %{id: :desc}
               ]
             } = query(%{sf: "gallery_id:7"})
    end

    test "an invalid gallery id falls back to the default sort" do
      assert %{sort: [%{first_seen_at: :desc}, %{id: :desc}]} = query(%{sf: "gallery_id:abc"})
    end
  end

  describe "Scope struct" do
    test "new stores the filter and pagination" do
      scope = Scope.new(%{match_all: %{}}, @pagination)

      assert scope.filter == %{match_all: %{}}
      assert scope.pagination == @pagination
    end

    test "casts a valid sort cursor for id" do
      scope = Scope.new(%{match_all: %{}}, @pagination, %{"sf" => "id", "sort" => ["123"]})

      assert scope.sort == [123]
    end

    test "rejects an invalid sort cursor for id" do
      scope = Scope.new(%{match_all: %{}}, @pagination, %{"sf" => "id", "sort" => ["3.14"]})

      assert scope.sort == nil
    end

    test "casts a valid sort cursor for first_seen_at" do
      scope = Scope.new(%{match_all: %{}}, @pagination, %{"sort" => ["123", "456"]})

      assert scope.sort == [123, 456]
    end

    test "rejects an invalid sort cursor for first_seen_at" do
      scope = Scope.new(%{match_all: %{}}, @pagination, %{"sort" => ["123"]})

      assert scope.sort == nil
    end

    test "casts a valid sort cursor for wilson_score" do
      scope =
        Scope.new(%{match_all: %{}}, @pagination, %{
          "sf" => "wilson_score",
          "sort" => ["3.14", "159"]
        })

      assert scope.sort == [3.14, 159]
    end

    test "rejects an invalid sort cursor for wilson_score" do
      scope =
        Scope.new(%{match_all: %{}}, @pagination, %{
          "sf" => "wilson_score",
          "sort" => ["abcd", "159"]
        })

      assert scope.sort == nil
    end

    test "casts a valid sort cursor for tag_count" do
      scope =
        Scope.new(%{match_all: %{}}, @pagination, %{"sf" => "tag_count", "sort" => ["12", "34"]})

      assert scope.sort == [12, 34]
    end

    test "defaults params and pagination" do
      scope = Scope.new(%{match_all: %{}}, @pagination)

      assert scope.q == nil
      assert scope.pagination == %{page_number: 1, page_size: 25}
    end
  end
end
