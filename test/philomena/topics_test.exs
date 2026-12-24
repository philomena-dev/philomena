defmodule Philomena.TopicsTest do
  use Philomena.DataCase, async: true

  import Philomena.AttributionFixtures
  import Philomena.ForumsFixtures
  import Philomena.PostsFixtures
  import Philomena.RulesFixtures
  import Philomena.TopicsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Events
  alias Philomena.Notifications
  alias Philomena.Notifications.ForumPostNotification
  alias Philomena.Posts
  alias Philomena.Posts.Post
  alias Philomena.Reports.Report
  alias Philomena.Topics
  alias Philomena.Topics.Topic
  alias Philomena.Topics.TopicPage
  alias Philomena.Users.User

  @ban actor_ban()

  # The request pagination map show_topic_page reads.
  @first_page %{page_number: 1, page_size: 25}

  defp post_notification?(topic, user) do
    Repo.exists?(
      from n in ForumPostNotification,
        where: n.topic_id == ^topic.id and n.user_id == ^user.id
    )
  end

  defp with_subscription(callback) when is_function(callback, 0) do
    :ok = Events.subscribe_events()
    callback.()
  after
    :ok = Events.unsubscribe_events()
  end

  describe "show_topic_page/5" do
    test "an anonymous visitor reaches a visible topic with raw posts and both changesets" do
      {forum, topic} = visible_topic()

      assert {:ok, %TopicPage{} = page} =
               Topics.show_topic_page(actor(), forum.short_name, topic.slug, nil, @first_page)

      assert page.forum.id == forum.id
      assert page.topic.id == topic.id

      # The page entries are raw Post structs, not rendered markup.
      assert [%Post{}] = page.posts.entries
      assert page.posts.page_size == 25

      assert page.watching == false
      # A topic with no poll reports its poll as inactive.
      assert page.poll_active == false

      assert %Ecto.Changeset{} = page.post_changeset
      assert %Ecto.Changeset{} = page.topic_changeset
    end

    test "renders an empty page for a topic without post rows" do
      {forum, topic} = visible_topic()
      Repo.delete_all(where(Post, topic_id: ^topic.id))

      assert {:ok, %TopicPage{posts: %{entries: [], total_entries: 0, total_pages: 0}}} =
               Topics.show_topic_page(actor(), forum.short_name, topic.slug, nil, @first_page)
    end

    test "applies pending and destroyed post visibility before presentation" do
      viewer = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      approved = post_fixture(topic, confirmed_user_fixture(), %{"body" => "approved"})

      own_pending =
        post_fixture(topic, viewer, %{"body" => "own pending"})
        |> Ecto.Changeset.change(approved: false)
        |> Repo.update!()

      ip_pending =
        post_fixture(topic, confirmed_user_fixture(), %{"body" => "same ip pending"})
        |> Ecto.Changeset.change(approved: false, ip: actor(viewer).ip)
        |> Repo.update!()

      other_pending =
        post_fixture(topic, confirmed_user_fixture(), %{"body" => "other pending"})
        |> Ecto.Changeset.change(approved: false, ip: random_ip())
        |> Repo.update!()

      destroyed =
        post_fixture(topic, confirmed_user_fixture(), %{"body" => "destroyed"})
        |> Ecto.Changeset.change(destroyed_content: true)
        |> Repo.update!()

      assert {:ok, page} =
               Topics.show_topic_page(
                 actor(viewer),
                 forum.short_name,
                 topic.slug,
                 nil,
                 @first_page
               )

      ids = Enum.map(page.posts.entries, & &1.id)
      assert approved.id in ids
      assert own_pending.id in ids
      assert ip_pending.id in ids
      refute other_pending.id in ids
      refute destroyed.id in ids
    end

    test "a moderator receives pending and destroyed posts from the page loader" do
      {forum, topic} = visible_topic()

      pending =
        post_fixture(topic, confirmed_user_fixture())
        |> Ecto.Changeset.change(approved: false)
        |> Repo.update!()

      destroyed =
        post_fixture(topic, confirmed_user_fixture())
        |> Ecto.Changeset.change(destroyed_content: true)
        |> Repo.update!()

      assert {:ok, page} =
               Topics.show_topic_page(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 nil,
                 @first_page
               )

      ids = Enum.map(page.posts.entries, & &1.id)
      assert pending.id in ids
      assert destroyed.id in ids
    end

    test "a hidden topic is unauthorized for a regular user" do
      user = confirmed_user_fixture()
      {forum, topic} = hidden_topic()

      assert Topics.show_topic_page(actor(user), forum.short_name, topic.slug, nil, @first_page) ==
               {:error, :unauthorized}
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.show_topic_page(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever",
               nil,
               @first_page
             ) == {:error, :not_found}
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.show_topic_page(
               actor(confirmed_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               nil,
               @first_page
             ) == {:error, :not_found}
    end

    test "a post_id naming a post on the second page derives that page over the pagination" do
      # The first post sits at topic_position 0; 25 replies fill positions 1..25,
      # so the last reply falls on page 2 (div(25, 25) + 1) even though the
      # pagination map asks for page 1.
      {forum, topic} = visible_topic()

      replies = for _ <- 1..25, do: post_fixture(topic)
      last = List.last(replies)
      assert last.topic_position == 25

      assert {:ok, page} =
               Topics.show_topic_page(
                 actor(),
                 forum.short_name,
                 topic.slug,
                 to_string(last.id),
                 %{
                   page_number: 1,
                   page_size: 25
                 }
               )

      assert page.posts.page_number == 2
      assert Enum.map(page.posts.entries, & &1.id) == [last.id]
    end

    test "pages cover every position when a destroyed post leaves post_count" do
      {forum, topic} = visible_topic()
      moderator = actor(moderator_user_fixture())
      [destroyed | _] = for _ <- 1..25, do: post_fixture(topic)

      {:ok, _} =
        Posts.create_post_hide(moderator, forum.short_name, topic.slug, "#{destroyed.id}", %{
          "deletion_reason" => "Spam"
        })

      {:ok, _} =
        Posts.create_post_delete(moderator, forum.short_name, topic.slug, "#{destroyed.id}")

      assert Repo.reload!(topic).post_count == 25

      assert {:ok, page} =
               Topics.show_topic_page(actor(), forum.short_name, topic.slug, nil, @first_page)

      assert page.posts.total_entries == 26
      assert page.posts.total_pages == 2
    end

    test "a subscribed user has watching set true" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      {:ok, _} = Topics.create_subscription(topic, user)

      assert {:ok, page} =
               Topics.show_topic_page(actor(user), forum.short_name, topic.slug, nil, @first_page)

      assert page.watching
    end

    test "loading the page clears the user's topic notification" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      {:ok, _} = Topics.create_subscription(topic, user)
      author = confirmed_user_fixture()
      post = hd(topic.posts)
      {:ok, 1} = Notifications.broadcast_forum_post(author, topic, post)
      assert post_notification?(topic, user)

      assert {:ok, _page} =
               Topics.show_topic_page(actor(user), forum.short_name, topic.slug, nil, @first_page)

      refute post_notification?(topic, user)
    end
  end

  describe "new_topic/2" do
    test "a banned actor is rejected before any loading" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Topics.new_topic(actor, "nonexistent") == {:error, :ban}
    end

    test "a regular actor gets the forum and a changeset seeded with a poll and one post" do
      forum = forum_fixture()

      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert {:ok, {loaded_forum, changeset}} = Topics.new_topic(actor, forum.short_name)

      assert loaded_forum.id == forum.id
      assert %Ecto.Changeset{} = changeset
      assert length(changeset.data.poll.options) == 2
      assert length(changeset.data.posts) == 1
    end

    test "an unknown forum is unauthorized for a regular actor" do
      assert Topics.new_topic(actor(confirmed_user_fixture()), "nonexistent") ==
               {:error, :not_found}
    end
  end

  describe "create_topic/3" do
    @valid_topic_params %{
      "title" => "A brand new topic",
      "anonymous" => "false",
      "posts" => %{"0" => %{"body" => "First post body"}}
    }

    test "a banned actor is rejected before any loading" do
      # verify_write_access runs first, so a banned actor is {:error, :ban} even
      # against a forum slug that does not exist.
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Topics.create_topic(actor, "nonexistent", @valid_topic_params) == {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      actor = actor(confirmed_user_fixture(), fingerprint: nil)

      assert Topics.create_topic(actor, "nonexistent", @valid_topic_params) ==
               {:error, :unauthorized}
    end

    test "a valid signed-in actor creates the topic with its first post" do
      forum = forum_fixture()
      user = confirmed_user_fixture()

      assert {:ok, %{topic: topic, forum: loaded_forum, post: post}} =
               Topics.create_topic(actor(user), forum.short_name, @valid_topic_params)

      assert loaded_forum.id == forum.id
      assert topic.title == "A brand new topic"
      assert topic.user_id == user.id
      assert post.topic_id == topic.id

      assert Repo.get(Topic, topic.id)
      assert Repo.reload!(post).body == "First post body"
    end

    test "an approved initial post increments the author's posts_count" do
      forum = forum_fixture()
      author = confirmed_user_fixture()
      before = Repo.get!(User, author.id).posts_count

      assert {:ok, %{topic: _topic, post: post}} =
               Topics.create_topic(actor(author), forum.short_name, @valid_topic_params)

      assert post.approved
      assert Repo.get!(User, author.id).posts_count == before + 1
    end

    test "a withheld initial post does not decrement the author's posts_count" do
      forum = forum_fixture()
      author = confirmed_user_fixture()
      before = Repo.get!(User, author.id).posts_count

      rule_fixture()
      |> Ecto.Changeset.change(name: "Approval")
      |> Repo.update!()

      params =
        put_in(@valid_topic_params, ["posts", "0", "body"], "First post https://spam.example/")

      assert {:ok, %{topic: _topic, post: post}} =
               Topics.create_topic(actor(author), forum.short_name, params)

      refute post.approved
      assert Repo.get!(User, author.id).posts_count == before
      assert Repo.aggregate(from(r in Report, where: r.post_id == ^post.id), :count) == 1
    end

    test "blank params yield the changeset error carrying the forum" do
      forum = forum_fixture()
      user = confirmed_user_fixture()

      params = %{
        "title" => "",
        "anonymous" => "false",
        "posts" => %{"0" => %{"body" => ""}}
      }

      assert {:error, error_forum, %Ecto.Changeset{}} =
               Topics.create_topic(actor(user), forum.short_name, params)

      assert error_forum.id == forum.id
    end

    test "an unknown forum is unauthorized for a valid actor" do
      assert Topics.create_topic(
               actor(confirmed_user_fixture()),
               "nonexistent",
               @valid_topic_params
             ) == {:error, :not_found}
    end

    test "an over-limit actor is rate limited and no topic is created" do
      # The :topic_create counter is primed past the limit, so the rate check
      # (after write-access, before the forum load and insert) refuses the write.
      forum = forum_fixture()
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :topic_create)

      assert Topics.create_topic(actor, forum.short_name, @valid_topic_params) ==
               {:error, :rate_limited}

      assert Repo.aggregate(from(t in Topic, where: t.forum_id == ^forum.id), :count) == 0
    end

    test "a successful create records the counter" do
      forum = forum_fixture()
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :topic_create)

      assert {:ok, %{topic: %Topic{}}} =
               Topics.create_topic(actor, forum.short_name, @valid_topic_params)

      assert rate_limit_count(actor, :topic_create) == "1"
    end

    test "the rate check precedes the forum load: over-limit against an unknown forum is still rate limited" do
      # load_authorized_forum runs after the rate check, so an over-limit actor
      # gets :rate_limited rather than the :unauthorized a missing forum yields.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :topic_create)

      assert Topics.create_topic(actor, "nonexistent", @valid_topic_params) ==
               {:error, :rate_limited}
    end
  end

  describe "update_topic/4" do
    test "a regular user cannot edit a topic title and it stays unchanged" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert Topics.update_topic(actor(user), forum.short_name, topic.slug, %{
               "title" => "New Title"
             }) == {:error, :unauthorized}

      assert Repo.reload!(topic).title == topic.title
    end

    test "a moderator updates the title" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {loaded_forum, updated_topic}} =
               Topics.update_topic(actor(moderator), forum.short_name, topic.slug, %{
                 "title" => "Renamed topic"
               })

      assert loaded_forum.id == forum.id
      assert updated_topic.title == "Renamed topic"
      assert Repo.reload!(topic).title == "Renamed topic"
    end

    test "a blank title yields the 3-tuple error and leaves the title unchanged" do
      # title_changeset requires the title, so a blank one surfaces as
      # {:error, forum, topic} (both the loaded forum and the pre-update topic).
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()
      original_title = topic.title

      assert {:error, error_forum, error_topic} =
               Topics.update_topic(actor(moderator), forum.short_name, topic.slug, %{
                 "title" => ""
               })

      assert error_forum.id == forum.id
      assert error_topic.id == topic.id
      assert Repo.reload!(topic).title == original_title
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.update_topic(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               %{"title" => "New Title"}
             ) == {:error, :not_found}
    end
  end

  describe "event publication" do
    test "create_topic/3 broadcasts the initial post with its topic and public forum" do
      forum = forum_fixture()

      with_subscription(fn ->
        assert {:ok, %{topic: topic, post: post}} =
                 Topics.create_topic(
                   actor(confirmed_user_fixture()),
                   forum.short_name,
                   @valid_topic_params
                 )

        post_id = post.id
        topic_id = topic.id
        forum_id = forum.id

        assert_receive %Events.PostCreate{
          post: %Post{id: ^post_id},
          topic: %Topic{id: ^topic_id},
          forum: %{id: ^forum_id}
        }
      end)
    end

    test "create_topic/3 does not broadcast for a staff-only forum" do
      forum = forum_fixture(access_level: "staff")

      with_subscription(fn ->
        assert {:ok, %{topic: topic}} =
                 Topics.create_topic(
                   actor(moderator_user_fixture()),
                   forum.short_name,
                   @valid_topic_params
                 )

        topic_id = topic.id
        refute_receive %Events.PostCreate{topic: %Topic{id: ^topic_id}}
      end)
    end
  end
end
