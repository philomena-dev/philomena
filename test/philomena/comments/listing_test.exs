defmodule Philomena.Comments.ListingTest do
  use Philomena.DataCase, async: true

  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments
  alias Philomena.Filters.Filter
  alias Philomena.Comments.{Comment, CommentHistory, CommentVersion}
  alias Philomena.Images.Image
  alias Philomena.Users.User

  @pagination %{page_number: 1, page_size: 25}

  @empty_filter %Filter{hidden_tag_ids: []}

  # Pulls the must_not exclusion list out of an unexecuted comment search
  # definition.
  defp must_not(definition), do: definition.body.query.bool.must_not

  # Creates an approved comment on `image`, its created_at fixed to a distinct
  # second so listing order is deterministic under the second-precision column.
  defp comment_at(image, offset) do
    comment_fixture(image, confirmed_user_fixture(), %{"body" => "Comment #{offset}"})
    |> Ecto.Changeset.change(created_at: DateTime.add(~U[2024-01-01 00:00:00Z], offset, :second))
    |> Repo.update!()
  end

  defp pending_comment(image, user \\ nil) do
    comment_fixture(image, user || confirmed_user_fixture())
    |> Ecto.Changeset.change(approved: false)
    |> Repo.update!()
  end

  defp destroyed_comment(image) do
    comment_fixture(image, confirmed_user_fixture())
    |> Ecto.Changeset.change(destroyed_content: true)
    |> Repo.update!()
  end

  defp oldest_first_user do
    user = confirmed_user_fixture()

    settings =
      user.settings
      |> Ecto.Changeset.change(comments_newest_first: false)
      |> Repo.update!()

    %{user | settings: settings}
  end

  describe "query_comments/4" do
    test "returns an error for an uncompilable query string" do
      assert {:error, msg} =
               Comments.query_comments(
                 actor(),
                 @empty_filter,
                 "created_at.gte:not-a-date",
                 @pagination
               )

      assert is_binary(msg)
    end
  end

  describe "show_comment/2 visibility matrix" do
    test "loads hidden comments and normalizes destroyed, pending, and hidden-parent rows" do
      author = confirmed_user_fixture()
      user = confirmed_user_fixture()
      moderator = moderator_user_fixture()
      comment_assistant = role_assistant_fixture("Comment")

      visible_image = image_with_unique_tag_fixture()
      visible_comment = comment_fixture(visible_image)
      hidden_comment = already_hidden_comment(visible_image)
      pending = pending_comment(visible_image, author)

      destroyed =
        visible_image
        |> already_hidden_comment()
        |> Ecto.Changeset.change(destroyed_content: true)
        |> Repo.update!()

      hidden_image = image_with_unique_tag_fixture(hidden_from_users: true)
      parent_hidden_comment = comment_fixture(hidden_image, moderator)

      for viewer <- [actor(), actor(user), actor(moderator), actor(comment_assistant)] do
        assert Comments.show_comment(viewer, "not-an-id") == {:error, :not_found}
        assert Comments.show_comment(viewer, "2147483647") == {:error, :not_found}
        assert Comments.show_comment(viewer, destroyed.id) == {:error, :not_found}

        assert {:ok, %{id: id}} = Comments.show_comment(viewer, visible_comment.id)
        assert id == visible_comment.id

        assert {:ok, %{id: id}} = Comments.show_comment(viewer, hidden_comment.id)
        assert id == hidden_comment.id
      end

      for viewer <- [actor(), actor(user)] do
        assert Comments.show_comment(viewer, pending.id) == {:error, :not_found}
      end

      for viewer <- [actor(author), actor(moderator), actor(comment_assistant)] do
        assert {:ok, %{id: id}} = Comments.show_comment(viewer, pending.id)
        assert id == pending.id
      end

      for viewer <- [actor(), actor(user), actor(comment_assistant)] do
        assert Comments.show_comment(viewer, parent_hidden_comment.id) ==
                 {:error, :unauthorized}
      end

      assert {:ok, %{id: id}} = Comments.show_comment(actor(moderator), parent_hidden_comment.id)
      assert id == parent_hidden_comment.id
    end
  end

  describe "list_comment_history/3" do
    # A public read routed by image id and comment id. It writes no moderation
    # log and runs no ban check; it authorizes :show on the image and, for a
    # hidden comment, :show on the comment.

    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "an anonymous actor reads the history of a visible comment", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture(), %{"body" => "A visible comment"})

      assert {:ok, %CommentHistory{} = history} =
               Comments.list_comment_history(actor(), "#{image.id}", "#{comment.id}")

      assert history.image.id == image.id
      assert history.comment.id == comment.id

      # The comment comes back with the associations the history page renders.
      assert %Philomena.Images.Image{} = history.comment.image
      assert %User{} = history.comment.user

      # A never-edited comment has recorded no versions.
      assert history.versions == []
    end

    test "an unknown image id is not found" do
      assert Comments.list_comment_history(actor(), "999999999", "1") == {:error, :not_found}
    end

    test "an unknown comment id on a real image is not found", %{image: image} do
      assert Comments.list_comment_history(actor(), "#{image.id}", "999999999") ==
               {:error, :not_found}
    end

    test "an anonymous actor cannot read the history of a hidden comment", %{image: image} do
      comment = already_hidden_comment(image)

      assert Comments.list_comment_history(actor(), "#{image.id}", "#{comment.id}") ==
               {:error, :unauthorized}
    end

    test "a regular user cannot read the history of a hidden comment", %{image: image} do
      comment = already_hidden_comment(image)

      assert Comments.list_comment_history(
               actor(confirmed_user_fixture()),
               "#{image.id}",
               "#{comment.id}"
             ) ==
               {:error, :unauthorized}
    end

    test "a moderator reads the history of a hidden comment", %{image: image} do
      comment = already_hidden_comment(image)

      assert {:ok, %CommentHistory{} = history} =
               Comments.list_comment_history(
                 actor(moderator_user_fixture()),
                 "#{image.id}",
                 "#{comment.id}"
               )

      assert history.comment.id == comment.id
      assert history.comment.hidden_from_users
      assert is_list(history.versions)
    end

    test "an edited comment reports the recorded version, its author, and the pre-edit body",
         %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "Original comment body"})

      {:ok, _} =
        Comments.update_comment(actor(author), image.id, comment.id, %{
          "body" => "Original comment body plus an edit",
          "edit_reason" => "typo fix"
        })

      assert {:ok, %CommentHistory{versions: [%CommentVersion{} = version]}} =
               Comments.list_comment_history(actor(), "#{image.id}", "#{comment.id}")

      # previous_body records the body as it stood before the edit, so the
      # single version carries the original text and names its editor.
      assert version.previous_body == "Original comment body"
      assert version.user.id == author.id
    end

    test "the history is capped at the most recent 25 versions", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "edit 0"})

      # Each update records one version, so 26 edits record 26 versions; the
      # query limits the result to 25.
      Enum.reduce(1..26, comment, fn n, current ->
        {:ok, {_image, updated}} =
          Comments.update_comment(actor(author), image.id, current.id, %{"body" => "edit #{n}"})

        updated
      end)

      assert {:ok, %CommentHistory{versions: versions}} =
               Comments.list_comment_history(actor(), "#{image.id}", "#{comment.id}")

      assert length(versions) == 25
    end
  end

  describe "load_image/3" do
    # Loads and per-action authorizes the image a comment listing or write hangs
    # off. It accepts an Actor and runs no ban check.

    test ":index on a visible image succeeds for an anonymous actor" do
      image = image_with_unique_tag_fixture()

      assert {:ok, %Image{} = loaded} =
               Comments.load_image(actor(), "#{image.id}", :index)

      assert loaded.id == image.id

      # The listing preloads are loaded on the returned image.
      assert is_list(loaded.tags)
      assert is_list(loaded.sources)
    end

    test ":show on a visible image succeeds for an anonymous actor" do
      image = image_with_unique_tag_fixture()

      assert {:ok, %Image{} = loaded} =
               Comments.load_image(actor(), "#{image.id}", :show)

      assert loaded.id == image.id
    end

    test ":show on a hidden image is unauthorized for a regular user" do
      image = image_with_unique_tag_fixture(%{hidden_from_users: true})

      assert Comments.load_image(
               actor(confirmed_user_fixture()),
               "#{image.id}",
               :show
             ) ==
               {:error, :unauthorized}
    end

    test ":create/:edit/:update require create_comment, rejecting a commenting-disabled image" do
      image = image_with_unique_tag_fixture(%{commenting_allowed: false})
      user = confirmed_user_fixture()

      assert Comments.load_image(actor(user), "#{image.id}", :create_comment) ==
               {:error, :unauthorized}
    end

    test ":create_comment on a comment-enabled image succeeds for a regular user" do
      image = image_with_unique_tag_fixture()

      assert {:ok, %Image{} = loaded} =
               Comments.load_image(
                 actor(confirmed_user_fixture()),
                 "#{image.id}",
                 :create_comment
               )

      assert loaded.id == image.id
    end

    test "a well-formed id naming no row is not found" do
      assert Comments.load_image(actor(confirmed_user_fixture()), "999999999", :index) ==
               {:error, :not_found}
    end

    test "an id that cannot name a row is not found" do
      assert Comments.load_image(actor(confirmed_user_fixture()), "abc", :index) ==
               {:error, :not_found}
    end
  end

  describe "show_comment/3" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "returns a visible comment with display preloads", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture(), %{"body" => "A visible comment"})

      assert {:ok, {_image, %Comment{} = loaded}} =
               Comments.show_comment(actor(), image.id, "#{comment.id}")

      assert loaded.id == comment.id
      assert %User{} = loaded.user
    end

    test "an anonymous actor loads a hidden comment but not another user's pending one",
         %{image: image} do
      hidden = already_hidden_comment(image)
      pending = pending_comment(image)

      assert {:ok, {_image, %Comment{id: id, hidden_from_users: true}}} =
               Comments.show_comment(actor(), image.id, "#{hidden.id}")

      assert id == hidden.id
      assert Comments.show_comment(actor(), image.id, pending.id) == {:error, :not_found}
    end

    test "an unknown comment id is not found", %{image: image} do
      assert Comments.show_comment(actor(), image.id, "999999999") ==
               {:error, :not_found}
    end
  end

  describe "load_report_target/3" do
    test "loads a visible comment through its image parent" do
      image = image_with_unique_tag_fixture()
      comment = comment_fixture(image)

      assert {:ok, loaded} =
               Comments.load_report_target(actor(), image.id, comment.id)

      assert loaded.id == comment.id
      assert loaded.image_id == image.id
    end

    test "normalizes malformed, missing, and mismatched IDs" do
      first_image = image_with_unique_tag_fixture()
      second_image = image_with_unique_tag_fixture()
      comment = comment_fixture(first_image)

      assert Comments.load_report_target(actor(), first_image.id, "bad") ==
               {:error, :not_found}

      assert Comments.load_report_target(actor(), first_image.id, "2147483647") ==
               {:error, :not_found}

      assert Comments.load_report_target(actor(), second_image.id, comment.id) ==
               {:error, :not_found}
    end

    test "rejects a hidden comment for a regular user" do
      image = image_with_unique_tag_fixture()
      comment = comment_fixture(image)

      hidden =
        comment
        |> Ecto.Changeset.change(hidden_from_users: true)
        |> Repo.update!()

      assert Comments.load_report_target(actor(confirmed_user_fixture()), image.id, hidden.id) ==
               {:error, :unauthorized}
    end
  end

  describe "comment_search_definition/4" do
    test "an anonymous viewer excludes deleted, non-approved, and hidden-tag comments" do
      filter = %Filter{hidden_tag_ids: [7, 8]}
      definition = Comments.comment_search_definition(actor(), filter, %{match_all: %{}})

      assert definition.module == Comment
      assert definition.body.query.bool.must == %{match_all: %{}}
      assert definition.body.sort == %{created_at: :desc}

      filters = must_not(definition)
      assert %{term: %{approved: false}} in filters
      assert %{term: %{"image.approved" => false}} in filters
      assert %{term: %{hidden_from_users: true}} in filters
      assert %{term: %{"image.hidden_from_users" => true}} in filters
      assert %{term: %{destroyed_content: true}} in filters
      assert %{terms: %{"image.tag_ids" => [7, 8]}} in filters
    end

    test "an authorized moderator drops deleted and non-approved excludes by default" do
      moderator = moderator_user_fixture()
      filter = %Filter{hidden_tag_ids: [7]}

      filters =
        must_not(Comments.comment_search_definition(actor(moderator), filter, %{match_all: %{}}))

      assert filters == [%{terms: %{"image.tag_ids" => [7]}}]
    end

    test "show_hidden false keeps public excludes for an authorized moderator" do
      moderator = moderator_user_fixture()

      filters =
        must_not(
          Comments.comment_search_definition(
            actor(moderator),
            @empty_filter,
            %{match_all: %{}},
            show_hidden: false
          )
        )

      assert %{
               bool: %{
                 must: [%{term: %{approved: false}}],
                 must_not: [%{term: %{true_author_id: moderator.id}}]
               }
             } in filters

      assert %{term: %{"image.approved" => false}} in filters
      assert %{term: %{hidden_from_users: true}} in filters
    end

    test "passes pagination through to the search window" do
      definition =
        Comments.comment_search_definition(
          actor(),
          @empty_filter,
          %{match_all: %{}},
          pagination: %{page_number: 3, page_size: 10}
        )

      assert definition.page_number == 3
      assert definition.page_size == 10
      assert definition.body.from == 20
      assert definition.body.size == 10
    end
  end

  describe "list_image_comments/3" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "returns a Scrivener page ordered newest first by default", %{image: image} do
      c1 = comment_at(image, 1)
      c2 = comment_at(image, 2)
      c3 = comment_at(image, 3)

      page = Comments.list_image_comments(actor(nil), image, page: 1, page_size: 25)

      assert %Scrivener.Page{} = page
      assert Enum.map(page.entries, & &1.id) == [c3.id, c2.id, c1.id]
    end

    test "orders oldest first for a user who reads oldest first", %{image: image} do
      c1 = comment_at(image, 1)
      c2 = comment_at(image, 2)
      c3 = comment_at(image, 3)

      page =
        Comments.list_image_comments(actor(oldest_first_user()), image,
          page: 1,
          page_size: 25
        )

      assert Enum.map(page.entries, & &1.id) == [c1.id, c2.id, c3.id]
    end

    test "an anonymous viewer sees approved and hidden comments, not pending or destroyed ones",
         %{image: image} do
      approved = comment_fixture(image, confirmed_user_fixture())
      hidden = already_hidden_comment(image)
      _pending = pending_comment(image)
      _destroyed = destroyed_comment(image)

      page = Comments.list_image_comments(actor(nil), image, page: 1, page_size: 25)

      assert Enum.sort(Enum.map(page.entries, & &1.id)) == Enum.sort([approved.id, hidden.id])
    end

    test "a signed-in user additionally sees their own non-approved comments",
         %{image: image} do
      author = confirmed_user_fixture()
      approved = comment_fixture(image, confirmed_user_fixture())
      own_pending = pending_comment(image, author)
      others_pending = pending_comment(image)

      page = Comments.list_image_comments(actor(author), image, page: 1, page_size: 25)
      ids = Enum.map(page.entries, & &1.id)

      assert approved.id in ids
      assert own_pending.id in ids
      refute others_pending.id in ids
    end

    test "authorized moderators see destroyed and non-approved comments", %{image: image} do
      approved = comment_fixture(image, confirmed_user_fixture())
      pending = pending_comment(image)
      destroyed = destroyed_comment(image)

      page =
        Comments.list_image_comments(actor(moderator_user_fixture()), image,
          page: 1,
          page_size: 25
        )

      ids = Enum.map(page.entries, & &1.id)

      assert approved.id in ids
      assert pending.id in ids
      assert destroyed.id in ids
    end
  end

  describe "list_comment_page/4" do
    setup do
      image = image_with_unique_tag_fixture()

      %{
        image: image,
        c1: comment_at(image, 1),
        c2: comment_at(image, 2),
        c3: comment_at(image, 3)
      }
    end

    test "returns the page a comment falls on for a newest-first reader",
         %{image: image, c1: c1, c2: c2, c3: c3} do
      # Newest first, page size 2: c3 and c2 share page 1, c1 falls to page 2.
      assert {:ok, {_image, 1}} =
               Comments.list_comment_page(actor(), image.id, c3.id, page_size: 2)

      assert {:ok, {_image, 1}} =
               Comments.list_comment_page(actor(), image.id, c2.id, page_size: 2)

      assert {:ok, {_image, 2}} =
               Comments.list_comment_page(actor(), image.id, c1.id, page_size: 2)
    end

    test "honors an oldest-first reader's direction", %{image: image, c1: c1, c2: c2, c3: c3} do
      user = oldest_first_user()

      # Oldest first, page size 2: c1 and c2 share page 1, c3 falls to page 2.
      assert {:ok, {_image, 1}} =
               Comments.list_comment_page(actor(user), image.id, c1.id, page_size: 2)

      assert {:ok, {_image, 1}} =
               Comments.list_comment_page(actor(user), image.id, c2.id, page_size: 2)

      assert {:ok, {_image, 2}} =
               Comments.list_comment_page(actor(user), image.id, c3.id, page_size: 2)
    end

    test "returns not-found when the comment does not belong to the image", %{image: image} do
      foreign = comment_fixture(image_with_unique_tag_fixture(), confirmed_user_fixture())

      assert Comments.list_comment_page(actor(), image, foreign.id, page_size: 2) ==
               {:error, :not_found}
    end
  end

  describe "last_comment_page/3" do
    test "returns the last page of a populated listing" do
      image = image_with_unique_tag_fixture()
      for offset <- 1..3, do: comment_at(image, offset)

      assert Comments.last_comment_page(actor(), image, page_size: 2) == 2
    end

    test "returns page 1 for an empty listing" do
      assert Comments.last_comment_page(actor(), image_with_unique_tag_fixture(), page_size: 2) ==
               1
    end

    test "counts only the comments visible to the viewer" do
      image = image_with_unique_tag_fixture()
      comment_fixture(image, confirmed_user_fixture())
      pending_comment(image)

      assert Comments.last_comment_page(actor(), image, page_size: 1) == 1

      assert Comments.last_comment_page(actor(moderator_user_fixture()), image, page_size: 1) ==
               2
    end
  end
end
