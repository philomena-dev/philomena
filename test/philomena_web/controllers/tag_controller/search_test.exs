defmodule PhilomenaWeb.TagController.SearchTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Philomena.ChannelsFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers
  alias Philomena.Images.Image
  alias Philomena.Repo
  alias Philomena.Tags.Tag

  setup do
    Search.clear_index!(Tag)
    Search.clear_index!(Image)
    :ok
  end

  describe "GET /tags" do
    test "renders matching tags for anonymous users", %{conn: conn} do
      tag = tag_fixture(name: "test searchable tag")
      _other = tag_fixture(name: "test unrelated tag")
      SearchHelpers.reindex_all!(Tag)

      conn = get(conn, ~p"/tags?tq=test searchable tag")
      response = html_response(conn, 200)

      assert response =~ "Tags - Derpibooru"
      assert response =~ "test searchable tag"
      refute response =~ "test unrelated tag"
      assert response =~ ~p"/tags/#{tag}"
    end

    test "lists all tags with the default query", %{conn: conn} do
      _one = tag_fixture(name: "test first tag")
      _two = tag_fixture(name: "test second tag")
      SearchHelpers.reindex_all!(Tag)

      conn = get(conn, ~p"/tags")
      response = html_response(conn, 200)

      assert response =~ "test first tag"
      assert response =~ "test second tag"
    end
  end

  describe "GET /tags/:slug" do
    test "renders a tag with its images for anonymous users", %{conn: conn} do
      tag = tag_fixture(name: "test shown tag")

      tag
      |> Ecto.Changeset.change(description: "A tag *described* in markdown.")
      |> Repo.update!()

      image = image_fixture(tags: "safe, test shown tag")
      SearchHelpers.reindex_all!(Image)

      conn = get(conn, ~p"/tags/#{tag}")
      response = html_response(conn, 200)

      assert response =~ "test shown tag - Tags - Derpibooru"
      assert response =~ "A tag <em>described</em> in markdown."
      assert response =~ ~p"/images/#{image.id}"
    end

    test "renders channel edit affordances only to channel moderators", %{conn: conn} do
      tag = tag_fixture(name: "artist:tag-channel-affordance")

      channel =
        listed_channel_fixture(%{"artist_tag" => tag.name}, %{title: "Tagged Stream"})

      anonymous_response = html_response(get(conn, ~p"/tags/#{tag}"), 200)
      assert anonymous_response =~ "Tagged Stream"
      refute anonymous_response =~ ~p"/channels/#{channel}/edit"

      moderator_response =
        html_response(get(log_in_user(conn, moderator_user_fixture()), ~p"/tags/#{tag}"), 200)

      assert moderator_response =~ "Tagged Stream"
      assert moderator_response =~ ~p"/channels/#{channel}/edit"
    end
  end
end
