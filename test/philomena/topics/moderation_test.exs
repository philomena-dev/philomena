defmodule Philomena.Topics.ModerationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.ForumsFixtures
  import Philomena.TopicsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Forums.Forum
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Topics
  alias Philomena.Topics.Topic

  # A locked topic in a normal forum, the shape delete_topic_lock/3 operates on.
  # Locking (unlike hiding) leaves the topic visible, so the loader still admits
  # a regular user.
  defp locked_topic do
    forum = forum_fixture()
    topic = topic_fixture(forum)

    moderator = moderator_user_fixture()

    {:ok, {_forum, locked}} =
      Topics.create_topic_lock(actor(moderator), forum.short_name, topic.slug, %{
        "lock_reason" => "Off topic"
      })

    {forum, locked}
  end

  # A sticky topic in a normal forum, the shape delete_topic_stick/3 operates on.
  # Sticking (like locking) leaves the topic visible, so the loader still admits
  # a regular user.
  defp sticky_topic do
    forum = forum_fixture()
    topic = topic_fixture(forum)
    moderator = moderator_user_fixture()

    {:ok, {_forum, sticky}} =
      Topics.create_topic_stick(actor(moderator), forum.short_name, topic.slug)

    {forum, sticky}
  end

  defp latest_moderation_log! do
    Repo.one!(from log in ModerationLog, order_by: [desc: log.id], limit: 1)
  end

  describe "create_topic_hide/4" do
    test "a regular user cannot hide a visible topic and the topic stays visible" do
      # The visibility loader clears a regular user on a normal, visible topic;
      # the block on the topic :hide permission is what denies the action.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert Topics.create_topic_hide(actor(user), forum.short_name, topic.slug, %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :unauthorized}

      refute Repo.reload!(topic).hidden_from_users
    end

    test "an anonymous actor cannot hide a visible topic" do
      # nil clears forum :show and topic visibility on normal content, but fails
      # the topic :hide permission, so this is a clean unauthorized rather than a
      # crash on the nil actor.
      {forum, topic} = visible_topic()

      assert Topics.create_topic_hide(actor(), forum.short_name, topic.slug, %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :unauthorized}

      refute Repo.reload!(topic).hidden_from_users
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.create_topic_hide(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever",
               "Spam"
             ) ==
               {:error, :not_found}
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.create_topic_hide(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               %{"deletion_reason" => "Spam"}
             ) ==
               {:error, :not_found}
    end

    test "a moderator hides the topic, setting the flag, reason, and deleter" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
                 "deletion_reason" => "Rule violation"
               })

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      hidden = Repo.reload!(topic)
      assert hidden.hidden_from_users
      assert hidden.deletion_reason == "Rule violation"
      assert hidden.deleted_by_id == moderator.id
    end

    test "a successful hide writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, _} =
               Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{
                 "deletion_reason" => "Rule violation"
               })

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Hide:create"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Deleted topic '#{topic.title}' (Rule violation) in #{forum.name}"
    end

    test "a missing reason errors and writes no moderation log" do
      # hide_changeset requires deletion_reason; create_topic_hide/4 surfaces the
      # normalized changeset failure as {:error, forum, topic} (both the loaded
      # forum and the pre-update topic) so the controller can still redirect.
      moderator = moderator_user_fixture()

      {forum, topic} = visible_topic()

      assert {:error, blank_forum, blank_topic} =
               Topics.create_topic_hide(actor(moderator), forum.short_name, topic.slug, %{})

      assert blank_forum.id == forum.id
      assert blank_topic.id == topic.id

      {nil_forum, nil_topic} = visible_topic()

      assert {:error, error_forum, error_topic} =
               Topics.create_topic_hide(
                 actor(moderator),
                 nil_forum.short_name,
                 nil_topic.slug,
                 %{}
               )

      assert error_forum.id == nil_forum.id
      assert error_topic.id == nil_topic.id

      refute Repo.reload!(topic).hidden_from_users
      refute Repo.reload!(nil_topic).hidden_from_users
      assert moderation_log_count() == 0
    end
  end

  describe "delete_topic_hide/3" do
    test "a regular user cannot reach a hidden topic through the visibility loader" do
      # delete_topic_hide/3 loads with show_hidden: false, so a hidden topic falls to
      # the topic :show check, which a regular user fails before :hide is even
      # considered.
      user = confirmed_user_fixture()
      {forum, topic} = hidden_topic()

      assert Topics.delete_topic_hide(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).hidden_from_users
    end

    test "an anonymous actor cannot reach a hidden topic" do
      {forum, topic} = hidden_topic()

      assert Topics.delete_topic_hide(actor(), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).hidden_from_users
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.delete_topic_hide(actor(confirmed_user_fixture()), "nonexistent", "whatever") ==
               {:error, :not_found}
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.delete_topic_hide(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}
    end

    test "a moderator restores a hidden topic, clearing the flag, reason, and deleter" do
      # Even though the loader passes show_hidden: false, a moderator may :show a
      # hidden topic, so the visibility loader admits it and :hide then permits
      # the restore; the moderator reaches and unhides the topic.
      moderator = moderator_user_fixture()
      {forum, topic} = hidden_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.delete_topic_hide(actor(moderator), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      restored = Repo.reload!(topic)
      refute restored.hidden_from_users
      assert restored.deletion_reason == ""
      assert restored.deleted_by_id == nil
    end

    test "a successful restore writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = hidden_topic()

      assert {:ok, _} = Topics.delete_topic_hide(actor(moderator), forum.short_name, topic.slug)

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Hide:delete"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Restored topic '#{topic.title}' in #{forum.name}"
    end
  end

  describe "create_topic_lock/4" do
    test "a regular user cannot lock a visible topic and the topic stays unlocked" do
      # The visibility loader clears a regular user on a normal, visible topic;
      # the block on the topic :hide permission is what denies the lock.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert Topics.create_topic_lock(actor(user), forum.short_name, topic.slug, %{
               "lock_reason" => "Off topic"
             }) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).locked_at == nil
    end

    test "an anonymous actor cannot lock a visible topic" do
      # nil clears forum :show and topic visibility on normal content, but fails
      # the topic :hide permission, so this is a clean unauthorized rather than a
      # crash on the nil actor.
      {forum, topic} = visible_topic()

      assert Topics.create_topic_lock(actor(), forum.short_name, topic.slug, %{
               "lock_reason" => "Off topic"
             }) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).locked_at == nil
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.create_topic_lock(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever",
               %{"lock_reason" => "Off topic"}
             ) == {:error, :not_found}
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.create_topic_lock(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               %{"lock_reason" => "Off topic"}
             ) == {:error, :not_found}
    end

    test "a moderator locks the topic, setting the timestamp, reason, and locker" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.create_topic_lock(actor(moderator), forum.short_name, topic.slug, %{
                 "lock_reason" => "Off topic"
               })

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      locked = Repo.reload!(topic)
      assert locked.locked_at != nil
      assert locked.lock_reason == "Off topic"
      assert locked.locked_by_id == moderator.id
    end

    test "a successful lock writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, _} =
               Topics.create_topic_lock(actor(moderator), forum.short_name, topic.slug, %{
                 "lock_reason" => "Off topic"
               })

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Lock:create"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Locked topic '#{topic.title}' (Off topic) in #{forum.name}"
    end

    test "a blank lock reason yields the 3-tuple error and writes no moderation log" do
      # lock_changeset requires lock_reason; create_topic_lock/4 surfaces the rejected
      # changeset as {:error, forum, topic} (both the loaded forum and the
      # pre-update topic) so the controller can still redirect.
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:error, error_forum, error_topic} =
               Topics.create_topic_lock(actor(moderator), forum.short_name, topic.slug, %{
                 "lock_reason" => ""
               })

      assert error_forum.id == forum.id
      assert error_topic.id == topic.id

      assert Repo.reload!(topic).locked_at == nil
      assert moderation_log_count() == 0
    end
  end

  describe "delete_topic_lock/3" do
    test "a regular user cannot unlock a topic and it stays locked" do
      # Locking leaves the topic visible, so the loader admits a regular user,
      # who is then denied by the topic :hide permission.
      user = confirmed_user_fixture()
      {forum, topic} = locked_topic()

      assert Topics.delete_topic_lock(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).locked_at != nil
    end

    test "an anonymous actor cannot unlock a topic" do
      {forum, topic} = locked_topic()

      assert Topics.delete_topic_lock(actor(), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).locked_at != nil
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.delete_topic_lock(actor(confirmed_user_fixture()), "nonexistent", "whatever") ==
               {:error, :not_found}
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.delete_topic_lock(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}
    end

    test "a moderator unlocks the topic, clearing the timestamp, reason, and locker" do
      moderator = moderator_user_fixture()
      {forum, topic} = locked_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.delete_topic_lock(actor(moderator), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      unlocked = Repo.reload!(topic)
      assert unlocked.locked_at == nil
      assert unlocked.lock_reason == ""
      assert unlocked.locked_by_id == nil
    end

    test "a successful unlock writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = locked_topic()

      assert {:ok, _} = Topics.delete_topic_lock(actor(moderator), forum.short_name, topic.slug)

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Lock:delete"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Unlocked topic '#{topic.title}' in #{forum.name}"
    end
  end

  describe "create_topic_stick/3" do
    test "a regular user cannot stick a visible topic and the topic stays unstuck" do
      # The visibility loader clears a regular user on a normal, visible topic;
      # the block on the topic :hide permission is what denies the stick.
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert Topics.create_topic_stick(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      refute Repo.reload!(topic).sticky
      assert moderation_log_count() == 0
    end

    test "an anonymous actor cannot stick a visible topic" do
      # nil clears forum :show and topic visibility on normal content, but fails
      # the topic :hide permission, so this is a clean unauthorized rather than a
      # crash on the nil actor.
      {forum, topic} = visible_topic()

      assert Topics.create_topic_stick(actor(), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      refute Repo.reload!(topic).sticky
      assert moderation_log_count() == 0
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.create_topic_stick(actor(confirmed_user_fixture()), "nonexistent", "whatever") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.create_topic_stick(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a moderator sticks the topic, setting the sticky flag" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.create_topic_stick(actor(moderator), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      assert Repo.reload!(topic).sticky
    end

    test "a successful stick writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:ok, _} = Topics.create_topic_stick(actor(moderator), forum.short_name, topic.slug)

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Stick:create"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Stickied topic '#{topic.title}' in #{forum.name}"
    end
  end

  describe "delete_topic_stick/3" do
    test "a regular user cannot unstick a topic and it stays sticky" do
      # Sticking leaves the topic visible, so the loader admits a regular user,
      # who is then denied by the topic :hide permission.
      user = confirmed_user_fixture()
      {forum, topic} = sticky_topic()

      assert Topics.delete_topic_stick(actor(user), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).sticky
      assert moderation_log_count() == 1
    end

    test "an anonymous actor cannot unstick a topic" do
      {forum, topic} = sticky_topic()

      assert Topics.delete_topic_stick(actor(), forum.short_name, topic.slug) ==
               {:error, :unauthorized}

      assert Repo.reload!(topic).sticky
      assert moderation_log_count() == 1
    end

    test "an unknown forum is unauthorized for a regular user" do
      assert Topics.delete_topic_stick(actor(confirmed_user_fixture()), "nonexistent", "whatever") ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "an existing forum with an unknown topic is not found" do
      forum = forum_fixture()

      assert Topics.delete_topic_stick(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic"
             ) ==
               {:error, :not_found}

      assert moderation_log_count() == 0
    end

    test "a moderator unsticks the topic, clearing the sticky flag" do
      moderator = moderator_user_fixture()
      {forum, topic} = sticky_topic()

      assert {:ok, {loaded_forum, loaded_topic}} =
               Topics.delete_topic_stick(actor(moderator), forum.short_name, topic.slug)

      assert loaded_forum.id == forum.id
      assert loaded_topic.id == topic.id

      refute Repo.reload!(topic).sticky
    end

    test "unsticking a non-sticky topic still succeeds" do
      # unstick_changeset sets the column unconditionally, so a topic that was
      # never sticky is a successful no-op rather than an error.
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()
      refute Repo.reload!(topic).sticky

      assert {:ok, {_forum, _topic}} =
               Topics.delete_topic_stick(actor(moderator), forum.short_name, topic.slug)

      refute Repo.reload!(topic).sticky
    end

    test "a successful unstick writes a byte-exact moderation log" do
      moderator = moderator_user_fixture()
      {forum, topic} = sticky_topic()

      assert {:ok, _} = Topics.delete_topic_stick(actor(moderator), forum.short_name, topic.slug)

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Stick:delete"
      assert log.subject_path == "/forums/#{forum.short_name}/topics/#{topic.slug}"
      assert log.body == "Unstickied topic '#{topic.title}' in #{forum.name}"
    end
  end

  describe "create_topic_move/4" do
    test "a regular user is not found with a malformed target" do
      user = confirmed_user_fixture()
      {forum, topic} = visible_topic()

      assert Topics.create_topic_move(actor(user), forum.short_name, topic.slug, %{
               "target_forum" => "garbage"
             }) == {:error, :not_found}

      assert Repo.reload!(topic).forum_id == forum.id
      assert moderation_log_count() == 0
    end

    test "an anonymous actor is unauthorized" do
      # nil clears forum :show and topic visibility on normal content, but fails
      # the topic :hide permission, so this is a clean unauthorized.
      {forum, topic} = visible_topic()
      target = forum_fixture()

      assert Topics.create_topic_move(actor(), forum.short_name, topic.slug, %{
               "target_forum" => target.short_name
             }) == {:error, :unauthorized}

      assert Repo.reload!(topic).forum_id == forum.id
      assert moderation_log_count() == 0
    end

    test "an unknown source forum is not-found for a regular user" do
      target = forum_fixture()

      assert Topics.create_topic_move(
               actor(confirmed_user_fixture()),
               "nonexistent",
               "whatever",
               %{
                 "target_forum" => target.short_name
               }
             ) == {:error, :not_found}
    end

    test "an existing source forum with an unknown topic is not found" do
      forum = forum_fixture()
      target = forum_fixture()

      assert Topics.create_topic_move(
               actor(moderator_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               %{"target_forum" => target.short_name}
             ) == {:error, :not_found}
    end

    test "a moderator moves the topic, changing forum_id and updating both forum counts" do
      moderator = moderator_user_fixture()
      forum = forum_fixture()
      topic = topic_fixture(forum)
      target = forum_fixture()

      # create_topic left the source forum at topic_count 1 and the empty target
      # at topic_count 0; the move engine's Multi shifts one topic across.
      assert Repo.reload!(forum).topic_count == 1
      assert Repo.reload!(target).topic_count == 0

      assert {:ok, {new_forum, moved_topic}} =
               Topics.create_topic_move(actor(moderator), forum.short_name, topic.slug, %{
                 "target_forum" => target.short_name
               })

      assert new_forum.id == target.id
      assert moved_topic.forum_id == target.id
      assert Repo.reload!(topic).forum_id == target.id

      assert Repo.reload!(forum).topic_count == 0
      assert Repo.reload!(target).topic_count == 1
    end

    test "a successful move writes a byte-exact moderation log against the NEW forum" do
      moderator = moderator_user_fixture()
      forum = forum_fixture()
      topic = topic_fixture(forum)
      target = forum_fixture()

      assert {:ok, _} =
               Topics.create_topic_move(actor(moderator), forum.short_name, topic.slug, %{
                 "target_forum" => target.short_name
               })

      log = latest_moderation_log!()
      assert log.user_id == moderator.id
      assert log.type == "Topic.Move:create"
      assert log.subject_path == "/forums/#{target.short_name}/topics/#{topic.slug}"
      assert log.body == "Topic '#{topic.title}' moved to #{target.name}"
    end

    test "a slug already taken in the target forum rejects the move" do
      moderator = moderator_user_fixture()
      forum = forum_fixture()
      target = forum_fixture()
      topic = topic_fixture(forum, nil, %{"title" => "Shared title"})
      _taken = topic_fixture(target, nil, %{"title" => "Shared title"})

      assert {:error, %Forum{} = source_forum, %Topic{} = rejected_topic} =
               Topics.create_topic_move(actor(moderator), forum.short_name, topic.slug, %{
                 "target_forum" => target.short_name
               })

      assert source_forum.id == forum.id
      assert rejected_topic.id == topic.id
      assert Repo.reload!(topic).forum_id == forum.id
      assert moderation_log_count() == 0
    end

    test "a moderator with empty params gets not-found" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:error, :not_found} =
               Topics.create_topic_move(actor(moderator), forum.short_name, topic.slug, %{})

      assert Repo.reload!(topic).forum_id == forum.id
      assert moderation_log_count() == 0
    end

    test "a moderator with a nonexistent target forum gets no move and no log" do
      moderator = moderator_user_fixture()
      {forum, topic} = visible_topic()

      assert {:error, :not_found} =
               Topics.create_topic_move(actor(moderator), forum.short_name, topic.slug, %{
                 "target_forum" => "nonexistent-forum"
               })

      assert Repo.reload!(topic).forum_id == forum.id
      assert moderation_log_count() == 0
    end
  end
end
