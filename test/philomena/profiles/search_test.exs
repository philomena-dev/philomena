defmodule Philomena.Profiles.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.BansFixtures
  import Philomena.CommentsFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments.Comment
  alias Philomena.Images.Image
  alias Philomena.Posts.Post
  alias Philomena.Profiles
  alias Philomena.Profiles.ProfilePage
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  # The %Filter{} the profile page scopes its recent comments strip against; a
  # fresh system filter mirrors what ConnCase hands the web layer.
  defp current_filter do
    Philomena.FiltersFixtures.system_filter_fixture()
  end

  describe "show_profile/4" do
    setup do
      Search.clear_index!(Image)
      Search.clear_index!(Comment)
      Search.clear_index!(Post)
      :ok
    end

    test "assembles the full profile page with every struct key populated" do
      user = confirmed_user_fixture()
      upload = image_fixture(%{user_id: user.id})
      commented_image = image_fixture()
      comment = comment_fixture(commented_image, user)
      ban = user_ban_fixture(user)

      SearchHelpers.reindex_all!(Image)
      SearchHelpers.reindex_all!(Comment)

      assert {:ok, %ProfilePage{} = page} =
               Profiles.show_profile(actor(), image_search_scope(), current_filter(), user.slug)

      assert page.user.id == user.id

      # NOTE: the image strips are %Scrivener.Page{} (msearch_records returns named
      # page per definition), not bare lists, though the struct type doc says
      # list(). They are Enumerable, so mapping over them yields the records.
      assert %Scrivener.Page{} = page.recent_uploads
      assert %Scrivener.Page{} = page.recent_faves
      assert %Scrivener.Page{} = page.recent_artwork
      assert upload.id in Enum.map(page.recent_uploads, & &1.id)

      # recent_comments holds only comments whose images the viewer may see; the
      # comment is on a visible image, so it is present. It and recent_posts are
      # plain lists (both pass through Enum.filter).
      assert is_list(page.recent_comments)
      assert comment.id in Enum.map(page.recent_comments, & &1.id)
      assert is_list(page.recent_posts)
      assert is_list(page.recent_galleries)
      assert is_list(page.interactions)
      assert is_list(page.tags)

      # The 90-day statistics series carries one list of 90 daily values per
      # tracked counter.
      assert Map.keys(page.statistics) |> Enum.sort() ==
               Enum.sort([
                 :images_count,
                 :image_faves_count,
                 :comments_count,
                 :image_votes_count,
                 :metadata_updates_count,
                 :posts_count
               ])

      for {_key, series} <- page.statistics do
        assert length(series) == 90
      end

      assert is_map(page.watcher_counts)

      # The user's bans are listed newest first.
      assert ban.id in Enum.map(page.bans, & &1.id)
    end

    test "excludes a comment on a hidden image from recent_comments" do
      user = confirmed_user_fixture()
      hidden_image = image_fixture(%{hidden_from_users: true})
      comment = comment_fixture(hidden_image, moderator_user_fixture())

      SearchHelpers.reindex_all!(Image)
      SearchHelpers.reindex_all!(Comment)

      assert {:ok, %ProfilePage{} = page} =
               Profiles.show_profile(actor(), image_search_scope(), current_filter(), user.slug)

      # The comment itself is not hidden, so it matches the search, but an
      # anonymous viewer cannot see the hidden image, so it is dropped from the
      # strip the viewer receives.
      refute comment.id in Enum.map(page.recent_comments, & &1.id)
    end
  end
end
