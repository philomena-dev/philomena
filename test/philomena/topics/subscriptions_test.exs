defmodule Philomena.Topics.SubscriptionsTest do
  use Philomena.DataCase, async: true

  import Philomena.AttributionFixtures
  import Philomena.ForumsFixtures
  import Philomena.TopicsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Notifications
  alias Philomena.Notifications.ForumPostNotification
  alias Philomena.Topics
  alias Philomena.Topics.Subscription

  defp subscribed?(topic, user) do
    Repo.exists?(
      from s in Subscription,
        where: s.topic_id == ^topic.id and s.user_id == ^user.id
    )
  end

  defp post_notification?(topic, user) do
    Repo.exists?(
      from n in ForumPostNotification,
        where: n.topic_id == ^topic.id and n.user_id == ^user.id
    )
  end

  defp subscription_count(topic, user) do
    Repo.aggregate(
      from(s in Subscription, where: s.topic_id == ^topic.id and s.user_id == ^user.id),
      :count
    )
  end

  describe "create_topic_subscription/3" do
    test "a regular user subscribes to a visible topic and the row is created" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.create_topic_subscription(actor(user), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id
      assert subscribed?(topic, user)
    end

    test "subscribing twice is idempotent and leaves a single row" do
      # create_subscription inserts with on_conflict: :nothing, so a repeat is a
      # successful no-op rather than a changeset error.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, _} =
               Topics.create_topic_subscription(actor(user), forum.short_name, topic.slug)

      assert {:ok, _} =
               Topics.create_topic_subscription(actor(user), forum.short_name, topic.slug)

      assert subscription_count(topic, user) == 1
    end

    test "a moderator subscribes to a visible topic" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {_forum, _topic}} =
               Topics.create_topic_subscription(actor(moderator), forum.short_name, topic.slug)

      assert subscribed?(topic, moderator)
    end

    test "an admin subscribes to a visible topic" do
      admin = admin_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {_forum, _topic}} =
               Topics.create_topic_subscription(actor(admin), forum.short_name, topic.slug)

      assert subscribed?(topic, admin)
    end

    test "an unknown forum slug is unauthorized for a regular user" do
      # An unknown short name loads nil, and authorizing nil for :show is
      # unauthorized for every non-admin actor.
      assert Topics.create_topic_subscription(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever"
             ) ==
               {:error, :not_found}
    end

    test "an unknown forum slug is unauthorized for anonymous" do
      assert Topics.create_topic_subscription(actor(), "nonexistent", "whatever") ==
               {:error, :not_found}
    end

    test "an existing forum with an unknown topic slug is not found" do
      forum = forum_fixture()

      assert Topics.create_topic_subscription(
               actor(confirmed_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}
    end

    test "a restricted forum is unauthorized for a regular user" do
      user = confirmed_user_fixture()
      forum = forum_fixture(access_level: "staff")
      topic = topic_fixture(forum)

      assert Topics.create_topic_subscription(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      refute subscribed?(topic, user)
    end

    test "a restricted forum is subscribable by a moderator" do
      moderator = moderator_user_fixture()
      forum = forum_fixture(access_level: "staff")
      topic = topic_fixture(forum)

      assert {:ok, {_forum, _topic}} =
               Topics.create_topic_subscription(actor(moderator), forum.short_name, topic.slug)

      assert subscribed?(topic, moderator)
    end

    test "a hidden topic is unauthorized for a regular user and no row is created" do
      # subscribe passes show_hidden: false, so a hidden topic falls to the
      # topic :show authorization, which a regular user fails.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      moderator = moderator_user_fixture()

      {:ok, {_forum, topic}} =
        Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
          "deletion_reason" => "test hiding"
        })

      assert Topics.create_topic_subscription(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      refute subscribed?(topic, user)
    end

    test "a hidden topic is subscribable by a moderator" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      {:ok, {_forum, topic}} =
        Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
          "deletion_reason" => "test hiding"
        })

      assert {:ok, {_forum, _topic}} =
               Topics.create_topic_subscription(actor(moderator), forum.short_name, topic.slug)

      assert subscribed?(topic, moderator)
    end

    test "anonymous cannot create_topic_subscription to a visible topic" do
      {forum, topic} = visible_topic()

      assert Topics.create_topic_subscription(actor(), forum.short_name, topic.slug) ==
               {:error, :unauthorized}
    end

    test "an admin with an unknown forum gets not-found" do
      assert Topics.create_topic_subscription(
               actor(admin_user_fixture()),
               "nonexistent",
               "whatever"
             ) ==
               {:error, :not_found}
    end
  end

  describe "delete_topic_subscription/3" do
    test "a regular user unsubscribes from a visible topic and the row is removed" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      {:ok, _} = Topics.create_subscription(topic, user)
      assert subscribed?(topic, user)

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.delete_topic_subscription(actor(user), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id
      refute subscribed?(topic, user)
    end

    test "unsubscribing with no existing subscription still succeeds" do
      # delete_subscription runs an unconditional delete_all and hard-matches
      # {:ok, _}, so the absence of a row is not an error.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      refute subscribed?(topic, user)

      assert {:ok, {_forum, _topic}} =
               Topics.delete_topic_subscription(actor(user), forum.short_name, topic.slug)

      refute subscribed?(topic, user)
    end

    test "a moderator unsubscribes from a visible topic" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()
      {:ok, _} = Topics.create_subscription(topic, moderator)

      assert {:ok, {_forum, _topic}} =
               Topics.delete_topic_subscription(actor(moderator), forum.short_name, topic.slug)

      refute subscribed?(topic, moderator)
    end

    test "a hidden topic can still be unsubscribed from by a regular user" do
      # unsubscribe passes show_hidden: true, so a topic hidden after the user
      # subscribed stays reachable for removal.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      {:ok, _} = Topics.create_subscription(topic, user)
      moderator = moderator_user_fixture()

      {:ok, {_forum, topic}} =
        Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
          "deletion_reason" => "test hiding"
        })

      assert {:ok, {_forum, _topic}} =
               Topics.delete_topic_subscription(actor(user), forum.short_name, topic.slug)

      refute subscribed?(topic, user)
    end

    test "an unknown forum slug is unauthorized for a regular user" do
      assert Topics.delete_topic_subscription(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever"
             ) ==
               {:error, :not_found}
    end

    test "an existing forum with an unknown topic slug is not found" do
      forum = forum_fixture()

      assert Topics.delete_topic_subscription(
               actor(confirmed_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}
    end

    test "a restricted forum is unauthorized for a regular user" do
      user = confirmed_user_fixture()
      forum = forum_fixture(access_level: "staff")
      topic = topic_fixture(forum)

      assert Topics.delete_topic_subscription(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}
    end
  end

  describe "create_topic_read/3" do
    test "an unknown forum slug is not found for a regular user" do
      # Divergence from create_topic_subscription/3: the read path loads the forum with a plain
      # required load and no authorization, so a missing forum is :not_found
      # rather than the :unauthorized that subscribe returns for a regular user.
      assert Topics.create_topic_read(actor(confirmed_user_fixture()), "nonexistent", "whatever") ==
               {:error, :not_found}
    end

    test "an unknown forum slug is not found for anonymous" do
      assert Topics.create_topic_read(actor(), "nonexistent", "whatever") == {:error, :not_found}
    end

    test "an existing forum with an unknown topic slug is not found" do
      forum = forum_fixture()

      assert Topics.create_topic_read(
               actor(confirmed_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}
    end

    test "a hidden topic is marked read by a regular user with no visibility gate" do
      # The read path loads the topic with show_hidden: true and runs no :show
      # authorization, so a regular user reaches a hidden topic that create_topic_subscription/3
      # would refuse with :unauthorized.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      moderator = moderator_user_fixture()

      {:ok, {_forum, topic}} =
        Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
          "deletion_reason" => "test hiding"
        })

      assert {:ok, loaded_topic} =
               Topics.create_topic_read(actor(user), forum.short_name, topic.slug)

      assert loaded_topic.id == topic.id
    end

    test "a staff-only forum cannot be marked read by a regular user" do
      user = confirmed_user_fixture()
      forum = forum_fixture(access_level: "staff")
      topic = topic_fixture(forum)

      assert Topics.create_topic_read(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}
    end

    test "success clears the topic notification for the user" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      # Arrange a real unread notification the way the read controller test does:
      # subscribe the user to the topic, then have another user post so a
      # ForumPostNotification lands for the subscriber.
      {:ok, _} = Topics.create_subscription(topic, user)
      author = confirmed_user_fixture()
      post = hd(topic.posts)
      {:ok, 1} = Notifications.broadcast_forum_post(author, topic, post)
      assert post_notification?(topic, user)

      assert {:ok, _topic} = Topics.create_topic_read(actor(user), forum.short_name, topic.slug)
      refute post_notification?(topic, user)
    end

    test "marking read is safe when the user has no notifications" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()
      refute post_notification?(topic, user)

      assert {:ok, loaded_topic} =
               Topics.create_topic_read(actor(user), forum.short_name, topic.slug)

      assert loaded_topic.id == topic.id
    end

    test "an anonymous actor marks read harmlessly and returns the topic" do
      # clear_topic_notification/2 forwards nil to the notification clear
      # service, which returns {:ok, 0}, so an anonymous actor reaching
      # a visible topic is a successful no-op rather than a crash (contrast
      # create_topic_subscription/3, where the anonymous actor's nil user raises BadMapError in
      # create_subscription).
      {forum, topic} = visible_topic()

      assert {:ok, loaded_topic} = Topics.create_topic_read(actor(), forum.short_name, topic.slug)
      assert loaded_topic.id == topic.id
    end
  end
end
