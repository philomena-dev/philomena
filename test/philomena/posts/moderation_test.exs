defmodule Philomena.Posts.ModerationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.ForumsFixtures
  import Philomena.PostsFixtures
  import Philomena.ReportsFixtures
  import Philomena.TopicsFixtures
  import Philomena.UsersFixtures

  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Posts
  alias Philomena.Posts.Post
  alias Philomena.Reports.Report
  alias Philomena.Forums
  alias Philomena.Forums.Forum
  alias Philomena.Topics.Topic
  alias Philomena.Users.User

  setup do
    forum = forum_fixture()
    topic = topic_fixture(forum)

    %{forum: forum, topic: topic}
  end

  defp route_parent(post_id) do
    post =
      case Philomena.IntegerId.parse(post_id) do
        {:ok, id} -> Repo.get(Post, id)
        :error -> nil
      end

    case post && Repo.preload(post, topic: :forum) do
      %Post{topic: topic} ->
        {topic.forum.short_name, topic.slug}

      nil ->
        forum = forum_fixture()
        topic = topic_fixture(forum)
        {forum.short_name, topic.slug}
    end
  end

  defp approve_post(actor, post_id) do
    {forum_slug, topic_slug} = route_parent(post_id)
    Posts.create_post_approve(actor, forum_slug, topic_slug, post_id)
  end

  defp hide_post(actor, post_id, attrs) do
    {forum_slug, topic_slug} = route_parent(post_id)
    Posts.create_post_hide(actor, forum_slug, topic_slug, post_id, attrs)
  end

  defp unhide_post(actor, post_id) do
    {forum_slug, topic_slug} = route_parent(post_id)
    Posts.delete_post_hide(actor, forum_slug, topic_slug, post_id)
  end

  defp destroy_post(actor, post_id) do
    {forum_slug, topic_slug} = route_parent(post_id)
    Posts.create_post_delete(actor, forum_slug, topic_slug, post_id)
  end

  describe "create_post_approve/2" do
    test "denies an anonymous actor", %{topic: topic} do
      {post, _author} = unapproved_post_fixture(topic)

      assert approve_post(actor(), "#{post.id}") == {:error, :unauthorized}
      refute Repo.reload!(post).approved
      no_moderation_logs!()
    end

    test "denies a regular user", %{topic: topic} do
      {post, _author} = unapproved_post_fixture(topic)

      assert approve_post(actor(confirmed_user_fixture()), "#{post.id}") ==
               {:error, :unauthorized}

      refute Repo.reload!(post).approved
      no_moderation_logs!()
    end

    test "a moderator approves the post, which is returned with topic and forum preloaded",
         %{forum: forum, topic: topic} do
      {post, _author} = unapproved_post_fixture(topic)
      moderator = moderator_user_fixture()

      assert {:ok, %Post{} = approved} = approve_post(actor(moderator), "#{post.id}")

      assert approved.id == post.id
      assert approved.approved
      assert %{topic: %{forum: %Forum{}}} = approved
      assert approved.topic.id == topic.id
      assert approved.topic.forum.id == forum.id

      assert Repo.reload!(post).approved
    end

    test "the moderation log names the post and topic byte-for-byte",
         %{forum: forum, topic: topic} do
      {post, _author} = unapproved_post_fixture(topic)
      moderator = moderator_user_fixture()

      assert {:ok, _} = approve_post(actor(moderator), "#{post.id}")

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Topic.Post.Approve:create"
      assert log.body == "Approved forum post ##{post.id} in topic '#{topic.title}'"

      assert log.subject_path ==
               "/forums/#{forum.short_name}/topics/#{topic.slug}?post_id=#{post.id}#post_#{post.id}"
    end

    test "approving closes only the post's approval reports", %{topic: topic} do
      {post, author} = unapproved_post_fixture(topic)
      moderator = moderator_user_fixture()
      approval = Repo.get_by!(Report, post_id: post.id, system: true, open: true)
      other = report_fixture(author, post_id: post.id)

      assert {:ok, %Post{approved: true}} = approve_post(actor(moderator), post.id)

      assert %Report{open: false, state: "closed", admin_id: admin_id} = Repo.reload!(approval)
      assert admin_id == moderator.id
      assert %Report{open: true, state: "open", admin_id: nil} = Repo.reload!(other)
    end

    test "only approved replies can be the last post", %{topic: topic, forum: forum} do
      previous = Repo.reload!(topic)
      {post, _} = unapproved_post_fixture(topic)
      assert Repo.reload!(topic).last_post_id == previous.last_post_id
      assert Repo.reload!(topic).last_replied_to_at == previous.last_replied_to_at
      assert Repo.reload!(forum).last_post_id == previous.last_post_id

      assert {:ok, _} = approve_post(actor(moderator_user_fixture()), post.id)
      assert Repo.reload!(topic).last_post_id == post.id
      assert Repo.reload!(forum).last_post_id == post.id
    end

    test "approving increments the author's forum posts_count by one", %{topic: topic} do
      {post, author} = unapproved_post_fixture(topic)
      before = Repo.get!(User, author.id).posts_count

      assert {:ok, _} = approve_post(actor(moderator_user_fixture()), "#{post.id}")

      assert Repo.get!(User, author.id).posts_count == before + 1
    end

    test "a well-formed id naming no row is not found" do
      assert approve_post(actor(moderator_user_fixture()), "999999999") ==
               {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found" do
      assert approve_post(actor(moderator_user_fixture()), "abc") == {:error, :not_found}
      no_moderation_logs!()
    end
  end

  describe "create_post_hide/3" do
    test "denies an anonymous actor", %{topic: topic} do
      post = visible_post(topic)

      assert hide_post(actor(), "#{post.id}", %{"deletion_reason" => "Spam"}) ==
               {:error, :unauthorized}

      refute Repo.reload!(post).hidden_from_users
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the post unchanged", %{topic: topic} do
      post = visible_post(topic)

      assert hide_post(actor(confirmed_user_fixture()), "#{post.id}", %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(post)
      refute reloaded.hidden_from_users
      assert reloaded.deletion_reason == ""
      no_moderation_logs!()
    end

    test "a moderator hides the post, which is returned with topic and forum preloaded",
         %{forum: forum, topic: topic} do
      post = visible_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, %Post{} = hidden} =
               hide_post(actor(moderator), "#{post.id}", %{"deletion_reason" => "Spam"})

      assert hidden.id == post.id
      assert hidden.hidden_from_users
      assert hidden.deletion_reason == "Spam"
      assert %{topic: %{forum: %Forum{}}} = hidden
      assert hidden.topic.id == topic.id
      assert hidden.topic.forum.id == forum.id

      reloaded = Repo.reload!(post)
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    test "closes reports by default and when close_reports is true", %{topic: topic} do
      moderator = moderator_user_fixture()

      for attrs <- [%{}, %{"close_reports" => "true"}] do
        post = visible_post(topic)
        report = report_fixture(post_id: post.id)
        params = Map.put(attrs, "deletion_reason", "Spam")

        assert {:ok, _} = hide_post(actor(moderator), post.id, params)

        assert Repo.reload!(post).hidden_from_users

        closed = Repo.reload!(report)
        refute closed.open
        assert closed.state == "closed"
        assert closed.admin_id == moderator.id
      end
    end

    test "hides the post and leaves reports open when close_reports is false", %{topic: topic} do
      moderator = moderator_user_fixture()
      post = visible_post(topic)
      report = report_fixture(post_id: post.id)

      assert {:ok, _} =
               hide_post(actor(moderator), post.id, %{
                 "deletion_reason" => "Spam",
                 "close_reports" => "false"
               })

      assert Repo.reload!(post).hidden_from_users
      assert %Report{open: true, state: "open", admin_id: nil} = Repo.reload!(report)
    end

    test "the moderation log names the post, topic, and reason byte-for-byte",
         %{forum: forum, topic: topic} do
      post = visible_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, _} =
               hide_post(actor(moderator), "#{post.id}", %{"deletion_reason" => "Spam"})

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Topic.Post.Hide:create"
      assert log.body == "Deleted forum post ##{post.id} in topic '#{topic.title}' (Spam)"

      assert log.subject_path ==
               "/forums/#{forum.short_name}/topics/#{topic.slug}?post_id=#{post.id}#post_#{post.id}"
    end

    test "hiding a topic's only post keeps the topic's place and the forum's last post",
         %{forum: forum, topic: topic} do
      moderator = moderator_user_fixture()
      created_at = DateTime.add(DateTime.utc_now(:second), -1, :hour)

      Repo.update_all(where(Topic, id: ^topic.id),
        set: [created_at: created_at, last_replied_to_at: created_at]
      )

      %{posts: [only_post]} = rejected_topic = topic_fixture(forum)
      last_replied_to_at = Repo.reload!(rejected_topic).last_replied_to_at

      assert {:ok, _} =
               hide_post(actor(moderator), "#{only_post.id}", %{"deletion_reason" => "Spam"})

      rejected_topic = Repo.reload!(rejected_topic)
      assert rejected_topic.last_post_id == nil
      assert rejected_topic.last_replied_to_at == last_replied_to_at
      assert Repo.reload!(forum).last_post_id == Repo.reload!(topic).last_post_id

      assert {:ok, %{topics: topics}} =
               Forums.show_forum_page(actor(moderator), forum.short_name, %{
                 page_number: 1,
                 page_size: 25
               })

      assert Enum.map(topics, & &1.id) == [rejected_topic.id, topic.id]
    end

    test "a blank deletion reason is a rejected changeset carrying the loaded post",
         %{topic: topic} do
      post = visible_post(topic)

      assert {:error, %Ecto.Changeset{data: %Post{} = returned}} =
               hide_post(actor(moderator_user_fixture()), "#{post.id}", %{
                 "deletion_reason" => ""
               })

      assert returned.id == post.id
      refute Repo.reload!(post).hidden_from_users
      no_moderation_logs!()
    end

    test "a well-formed id naming no row is not found" do
      assert hide_post(actor(moderator_user_fixture()), "999999999", %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found" do
      assert hide_post(actor(moderator_user_fixture()), "abc", %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :not_found}

      no_moderation_logs!()
    end
  end

  describe "delete_post_hide/2" do
    test "denies an anonymous actor", %{topic: topic} do
      post = already_hidden_post(topic)

      assert unhide_post(actor(), "#{post.id}") == {:error, :unauthorized}
      assert Repo.reload!(post).hidden_from_users
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the post hidden", %{topic: topic} do
      post = already_hidden_post(topic)

      assert unhide_post(actor(confirmed_user_fixture()), "#{post.id}") ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(post)
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
      no_moderation_logs!()
    end

    test "a moderator restores the post, which is returned with topic and forum preloaded",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, %Post{} = restored} = unhide_post(actor(moderator), "#{post.id}")

      assert restored.id == post.id
      refute restored.hidden_from_users
      assert restored.deletion_reason == ""
      assert %{topic: %{forum: %Forum{}}} = restored
      assert restored.topic.id == topic.id
      assert restored.topic.forum.id == forum.id

      reloaded = Repo.reload!(post)
      refute reloaded.hidden_from_users
      assert reloaded.deletion_reason == ""
    end

    test "the moderation log names the post and topic byte-for-byte",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, _} = unhide_post(actor(moderator), "#{post.id}")

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Topic.Post.Hide:delete"
      assert log.body == "Restored forum post ##{post.id} in topic '#{topic.title}'"

      assert log.subject_path ==
               "/forums/#{forum.short_name}/topics/#{topic.slug}?post_id=#{post.id}#post_#{post.id}"
    end

    test "a well-formed id naming no row is not found" do
      assert unhide_post(actor(moderator_user_fixture()), "999999999") ==
               {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found" do
      assert unhide_post(actor(moderator_user_fixture()), "abc") == {:error, :not_found}
      no_moderation_logs!()
    end
  end

  describe "create_post_delete/2" do
    test "denies an anonymous actor, leaving the body intact", %{topic: topic} do
      post = already_hidden_post(topic)

      assert destroy_post(actor(), "#{post.id}") == {:error, :unauthorized}

      reloaded = Repo.reload!(post)
      assert reloaded.body == "Rule-breaking post"
      refute reloaded.destroyed_content
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the body intact", %{topic: topic} do
      post = already_hidden_post(topic)

      assert destroy_post(actor(confirmed_user_fixture()), "#{post.id}") ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(post)
      assert reloaded.body == "Rule-breaking post"
      refute reloaded.destroyed_content
      no_moderation_logs!()
    end

    test "a moderator destroys the post, which is returned with topic and forum preloaded",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, %Post{} = destroyed} = destroy_post(actor(moderator), "#{post.id}")

      assert destroyed.id == post.id
      assert %{topic: %{forum: %Forum{}}} = destroyed
      assert destroyed.topic.id == topic.id
      assert destroyed.topic.forum.id == forum.id

      # The destroy engine blanks the body and marks the content destroyed. It
      # requires the post to already be hidden and preserves its hidden state.
      reloaded = Repo.reload!(post)
      assert reloaded.body == ""
      assert reloaded.destroyed_content
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    # The engine authorizes :hide and never inspects hidden_from_users, so an
    # already-hidden post is destroyable too; it keeps its hidden flag and reason
    # while the text is wiped.
    test "destroys an already-hidden post, keeping its hidden flag and reason", %{topic: topic} do
      post = already_hidden_post(topic)

      # Set up through the log-free engine, so no log exists before the destroy.
      no_moderation_logs!()

      assert {:ok, %Post{}} = destroy_post(actor(moderator_user_fixture()), "#{post.id}")

      reloaded = Repo.reload!(post)
      assert reloaded.body == ""
      assert reloaded.destroyed_content
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    test "destroying an approved post decrements the author's posts_count",
         %{topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author, %{"body" => "An approved post"})
      before = Repo.get!(User, author.id).posts_count

      assert post.approved

      assert {:ok, _} =
               Posts.create_post_hide(
                 actor(moderator_user_fixture()),
                 topic.forum.short_name,
                 topic.slug,
                 post.id,
                 %{"deletion_reason" => "Spam"}
               )

      assert {:ok, _} = destroy_post(actor(moderator_user_fixture()), "#{post.id}")
      assert Repo.get!(User, author.id).posts_count == before - 1
    end

    test "destroying a withheld post does not decrement the author's posts_count",
         %{topic: topic} do
      {post, author} = unapproved_post_fixture(topic)
      before = Repo.get!(User, author.id).posts_count

      refute post.approved

      assert {:ok, _} =
               Posts.create_post_hide(
                 actor(moderator_user_fixture()),
                 topic.forum.short_name,
                 topic.slug,
                 post.id,
                 %{"deletion_reason" => "Spam"}
               )

      assert {:ok, _} = destroy_post(actor(moderator_user_fixture()), "#{post.id}")
      assert Repo.get!(User, author.id).posts_count == before
    end

    test "the moderation log names the post and topic byte-for-byte",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)
      moderator = moderator_user_fixture()

      assert {:ok, _} = destroy_post(actor(moderator), "#{post.id}")

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Topic.Post.Delete:create"
      assert log.body == "Destroyed forum post ##{post.id} in topic '#{topic.title}'"

      assert log.subject_path ==
               "/forums/#{forum.short_name}/topics/#{topic.slug}?post_id=#{post.id}#post_#{post.id}"
    end

    test "a well-formed id naming no row is not found" do
      assert destroy_post(actor(moderator_user_fixture()), "999999999") ==
               {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found" do
      assert destroy_post(actor(moderator_user_fixture()), "abc") == {:error, :not_found}
      no_moderation_logs!()
    end
  end
end
