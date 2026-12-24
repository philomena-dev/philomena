defmodule Philomena.Comments.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments
  alias Philomena.Filters.Filter
  alias Philomena.Comments.Comment
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  @pagination %{page_number: 1, page_size: 25}

  @empty_filter %Filter{hidden_tag_ids: []}

  setup do
    Search.clear_index!(Comment)
    :ok
  end

  defp pending_comment(image, user) do
    comment_fixture(image, user)
    |> Ecto.Changeset.change(approved: false)
    |> Repo.update!()
  end

  describe "query_comments/4" do
    test "finds an indexed comment with preloads for an anonymous viewer" do
      user = user_fixture()
      image = image_fixture()
      comment = comment_fixture(image, user, %{"body" => "Test grapefruit comment"})
      SearchHelpers.reindex_all!(Comment)

      assert {:ok, results} =
               Comments.query_comments(actor(), @empty_filter, "grapefruit", @pagination)

      assert [entry] = results.entries
      assert entry.id == comment.id

      # Display preloads are loaded on the returned records.
      assert %Philomena.Users.User{} = entry.user
      assert is_list(entry.image.tags)
      assert is_list(entry.image.sources)
    end

    test "excludes a hidden comment from an anonymous viewer" do
      image = image_fixture()
      comment = comment_fixture(image, nil, %{"body" => "Test grapefruit comment"})

      comment
      |> Ecto.Changeset.change(hidden_from_users: true)
      |> Repo.update!()

      SearchHelpers.reindex_all!(Comment)

      assert {:ok, results} =
               Comments.query_comments(actor(), @empty_filter, "grapefruit", @pagination)

      assert results.entries == []
    end

    test "includes a hidden comment for a moderator" do
      moderator = moderator_user_fixture()
      image = image_fixture()
      comment = comment_fixture(image, nil, %{"body" => "Test grapefruit comment"})

      comment
      |> Ecto.Changeset.change(hidden_from_users: true)
      |> Repo.update!()

      SearchHelpers.reindex_all!(Comment)

      assert {:ok, results} =
               Comments.query_comments(
                 actor(moderator),
                 @empty_filter,
                 "grapefruit",
                 @pagination
               )

      assert [entry] = results.entries
      assert entry.id == comment.id
    end

    test "uses abilities independently for hidden-comment visibility and sensitive fields" do
      image = image_fixture()
      comment = comment_fixture(image, nil, %{"body" => "Test grapefruit comment"})

      comment
      |> Ecto.Changeset.change(hidden_from_users: true)
      |> Repo.update!()

      assistant = assistant_user_fixture()
      comment_assistant = %{assistant | role_map: %{"Comment" => %{"moderator" => []}}}
      SearchHelpers.reindex_all!(Comment)

      assert {:ok, plain_results} =
               Comments.query_comments(
                 actor(assistant),
                 @empty_filter,
                 "grapefruit",
                 @pagination
               )

      assert plain_results.entries == []

      assert {:ok, scoped_results} =
               Comments.query_comments(
                 actor(comment_assistant),
                 @empty_filter,
                 "grapefruit",
                 @pagination
               )

      assert Enum.map(scoped_results.entries, & &1.id) == [comment.id]

      ip_query = "ip:#{comment.ip}"

      assert {:ok, assistant_ip_results} =
               Comments.query_comments(
                 actor(comment_assistant),
                 @empty_filter,
                 ip_query,
                 @pagination
               )

      assert assistant_ip_results.entries == []

      assert {:ok, moderator_ip_results} =
               Comments.query_comments(
                 actor(moderator_user_fixture()),
                 @empty_filter,
                 ip_query,
                 @pagination
               )

      assert Enum.map(moderator_ip_results.entries, & &1.id) == [comment.id]
    end

    test "shows a pending comment to its author but not to another user" do
      author = confirmed_user_fixture()
      image = image_fixture()
      comment = pending_comment(image, author)
      Repo.update!(Ecto.Changeset.change(comment, body: "Test grapefruit comment"))
      SearchHelpers.reindex_all!(Comment)

      assert {:ok, %{entries: [%Comment{id: id}]}} =
               Comments.query_comments(actor(author), @empty_filter, "grapefruit", @pagination)

      assert id == comment.id

      assert {:ok, %{entries: []}} =
               Comments.query_comments(
                 actor(confirmed_user_fixture()),
                 @empty_filter,
                 "grapefruit",
                 @pagination
               )
    end

    test "excludes a comment on an image carrying a hidden tag" do
      image = image_fixture(tags: "grimdark")
      tag = Enum.find(image.tags, &(&1.name == "grimdark"))
      _comment = comment_fixture(image, nil, %{"body" => "Test grapefruit comment"})
      SearchHelpers.reindex_all!(Comment)

      hidden_filter = %Filter{hidden_tag_ids: [tag.id]}

      assert {:ok, results} =
               Comments.query_comments(actor(), hidden_filter, "grapefruit", @pagination)

      assert results.entries == []

      # The same comment is visible when the tag is not hidden.
      assert {:ok, results} =
               Comments.query_comments(actor(), @empty_filter, "grapefruit", @pagination)

      assert [_entry] = results.entries
    end
  end
end
