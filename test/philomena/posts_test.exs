defmodule Philomena.PostsTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.ForumsFixtures
  import Philomena.PostsFixtures
  import Philomena.RulesFixtures
  import Philomena.TopicsFixtures
  import Philomena.UsersFixtures

  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Events
  alias Philomena.Posts
  alias Philomena.Posts.Post
  alias Philomena.Posts.PostVersion
  alias Philomena.Reports.Report
  alias Philomena.Forums.Forum
  alias Philomena.Topics.Topic
  alias Philomena.Users.User

  @ban actor_ban()

  setup do
    forum = forum_fixture()
    topic = topic_fixture(forum)

    %{forum: forum, topic: topic}
  end

  defp with_subscription(callback) when is_function(callback, 0) do
    :ok = Events.subscribe_events()
    callback.()
  after
    :ok = Events.unsubscribe_events()
  end

  describe "communication visibility" do
    test "a pending post is visible only to its author, matching IP, and staff", %{
      forum: forum,
      topic: topic
    } do
      {post, author} = unapproved_post_fixture(topic)
      other = confirmed_user_fixture()

      assert {:ok, loaded} =
               Posts.show_topic_post(actor(author), forum.short_name, topic.slug, post.id)

      assert loaded.id == post.id

      assert Posts.show_topic_post(actor(other), forum.short_name, topic.slug, post.id) ==
               {:error, :not_found}

      assert {:ok, _loaded} =
               Posts.show_topic_post(
                 actor(other, ip: post.ip),
                 forum.short_name,
                 topic.slug,
                 post.id
               )

      assert {:ok, _loaded} =
               Posts.show_topic_post(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 post.id
               )
    end

    test "a destroyed post is unavailable to ordinary viewers but remains visible to staff", %{
      forum: forum,
      topic: topic
    } do
      post =
        post_fixture(topic, confirmed_user_fixture())
        |> Ecto.Changeset.change(destroyed_content: true)
        |> Repo.update!()

      assert Posts.show_topic_post(actor(), forum.short_name, topic.slug, post.id) ==
               {:error, :not_found}

      assert {:ok, loaded} =
               Posts.show_topic_post(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 post.id
               )

      assert loaded.id == post.id
    end
  end

  describe "parent scoping" do
    test "moderation actions cannot address a post through another topic", %{
      forum: forum,
      topic: topic
    } do
      moderator = moderator_user_fixture()
      wrong_topic = topic_fixture(forum)
      {unapproved, _author} = unapproved_post_fixture(topic)
      visible = visible_post(topic)
      hidden = already_hidden_post(topic)

      assert Posts.create_post_approve(
               actor(moderator),
               forum.short_name,
               wrong_topic.slug,
               unapproved.id
             ) == {:error, :not_found}

      assert Posts.create_post_hide(
               actor(moderator),
               forum.short_name,
               wrong_topic.slug,
               visible.id,
               %{"deletion_reason" => "Spam"}
             ) == {:error, :not_found}

      assert Posts.delete_post_hide(
               actor(moderator),
               forum.short_name,
               wrong_topic.slug,
               hidden.id
             ) == {:error, :not_found}

      assert Posts.create_post_delete(
               actor(moderator),
               forum.short_name,
               wrong_topic.slug,
               visible.id
             ) == {:error, :not_found}

      refute Repo.reload!(unapproved).approved
      refute Repo.reload!(visible).hidden_from_users
      refute Repo.reload!(visible).destroyed_content
      assert Repo.reload!(hidden).hidden_from_users
      no_moderation_logs!()
    end
  end

  describe "list_post_history/4" do
    # Unlike the moderation actions above, list_post_history is a public read routed
    # by forum short name and topic slug (not a bare post id), so it takes the
    # loaded topic's addressing rather than a raw "#{post.id}" string.

    test "an anonymous actor reads the history of a visible post",
         %{forum: forum, topic: topic} do
      [post] = topic.posts

      assert {:ok, {loaded_topic, %Post{} = loaded_post, versions}} =
               Posts.list_post_history(actor(), forum.short_name, topic.slug, "#{post.id}")

      assert loaded_topic.id == topic.id
      assert loaded_post.id == post.id

      # The post comes back with the associations the history page renders.
      assert %{topic: %{forum: %Forum{}}} = loaded_post
      assert loaded_post.topic.id == topic.id
      assert loaded_post.topic.forum.id == forum.id

      # A never-edited post has recorded no versions.
      assert versions == []
    end

    test "an unknown forum is not found", %{topic: topic} do
      [post] = topic.posts

      assert Posts.list_post_history(actor(), "nonexistent", topic.slug, "#{post.id}") ==
               {:error, :not_found}
    end

    test "an unknown topic in a real forum is not found", %{forum: forum} do
      assert Posts.list_post_history(actor(), forum.short_name, "nonexistent", "1") ==
               {:error, :not_found}
    end

    test "an unknown post id in a real topic is not found", %{forum: forum, topic: topic} do
      assert Posts.list_post_history(actor(), forum.short_name, topic.slug, "999999999") ==
               {:error, :not_found}
    end

    test "an anonymous actor cannot read the history of a hidden post",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)

      assert Posts.list_post_history(actor(), forum.short_name, topic.slug, "#{post.id}") ==
               {:error, :unauthorized}
    end

    test "a regular user cannot read the history of a hidden post",
         %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)

      assert Posts.list_post_history(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               "#{post.id}"
             ) ==
               {:error, :unauthorized}
    end

    test "a moderator reads the history of a hidden post", %{forum: forum, topic: topic} do
      post = already_hidden_post(topic)

      assert {:ok, {_topic, %Post{} = loaded_post, versions}} =
               Posts.list_post_history(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 "#{post.id}"
               )

      assert loaded_post.id == post.id
      assert loaded_post.hidden_from_users
      assert is_list(versions)
    end

    test "an edited post reports the recorded version, its author, and the pre-edit body",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author, %{"body" => "Original post body"})

      {:ok, _} =
        Posts.update_post(actor(author), forum.short_name, topic.slug, post.id, %{
          "body" => "Original post body plus an edit",
          "edit_reason" => "typo fix"
        })

      assert {:ok, {_topic, _post, [%PostVersion{} = version]}} =
               Posts.list_post_history(actor(), forum.short_name, topic.slug, "#{post.id}")

      # previous_body records the body as it stood before the edit, so the
      # single version carries the original text and names its editor.
      assert version.previous_body == "Original post body"
      assert version.user.id == author.id
    end

    test "the history is capped at the most recent 25 versions",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author, %{"body" => "edit 0"})

      # Each update records one version, so 26 edits record 26 versions; the
      # query limits the result to 25. Database ids break same-second timestamp
      # ties, so the most recently serialized edit is first.
      Enum.reduce(1..26, post, fn n, current ->
        {:ok, updated} =
          Posts.update_post(actor(author), forum.short_name, topic.slug, current.id, %{
            "body" => "edit #{n}"
          })

        updated
      end)

      assert {:ok, {_topic, _post, versions}} =
               Posts.list_post_history(actor(), forum.short_name, topic.slug, "#{post.id}")

      assert length(versions) == 25
    end
  end

  describe "load_report_target/4" do
    test "loads a visible post through its forum and topic parents" do
      forum = forum_fixture()
      topic = topic_fixture(forum)
      post = hd(topic.posts)

      assert {:ok, loaded} =
               Posts.load_report_target(actor(), forum.short_name, topic.slug, post.id)

      assert loaded.id == post.id
      assert loaded.topic.id == topic.id
      assert loaded.topic.forum.id == forum.id
    end

    test "normalizes malformed, missing, and mismatched route locators" do
      first_forum = forum_fixture()
      second_forum = forum_fixture()
      topic = topic_fixture(first_forum)
      post = hd(topic.posts)

      assert Posts.load_report_target(
               actor(),
               first_forum.short_name,
               topic.slug,
               "not-an-id"
             ) == {:error, :not_found}

      assert Posts.load_report_target(
               actor(),
               second_forum.short_name,
               topic.slug,
               post.id
             ) == {:error, :not_found}

      assert Posts.load_report_target(
               actor(),
               first_forum.short_name,
               "missing-topic",
               post.id
             ) == {:error, :not_found}
    end

    test "rejects a hidden post for a regular user" do
      forum = forum_fixture()
      topic = topic_fixture(forum)
      post = hd(topic.posts)

      hidden =
        post
        |> Ecto.Changeset.change(hidden_from_users: true)
        |> Repo.update!()

      assert Posts.load_report_target(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               hidden.id
             ) == {:error, :unauthorized}
    end
  end

  describe "create_post/4" do
    # This is a write, so it runs verify_write_access first (ban -> :ban,
    # missing fingerprint -> :unauthorized), both before any loading, then the
    # forum/topic load-and-authorize chain and finally the insert engine.

    test "a banned actor is rejected before any loading, even with an unknown forum" do
      # verify_write_access runs first, so a banned actor is {:error, :ban} even
      # against a forum slug that does not exist (a missing forum would otherwise
      # surface as :unauthorized). Getting :ban pins that the ban check precedes
      # the load.
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Posts.create_post(actor, "nonexistent", "whatever", %{"body" => "Hi"}) ==
               {:error, :ban}
    end

    test "an actor with no fingerprint is unauthorized before any loading" do
      # The fingerprint requirement precedes loading, so a missing forum still
      # answers unauthorized from the write-access gate rather than the loader.
      anonymous = actor(nil, fingerprint: nil)

      assert Posts.create_post(anonymous, "nonexistent", "whatever", %{"body" => "Hi"}) ==
               {:error, :unauthorized}
    end

    test "a valid anonymous fingerprinted actor creates a post with no author",
         %{forum: forum, topic: topic} do
      # actor(nil) carries the shared fingerprint, so it clears verify_write_access
      # and reaches the public forum/topic create; the engine records the post
      # with a nil user (anonymous attribution).
      assert {:ok, %Post{} = post} =
               Posts.create_post(actor(nil, ip: random_ip()), forum.short_name, topic.slug, %{
                 "body" => "An anonymous reply"
               })

      assert post.user_id == nil
      assert post.body == "An anonymous reply"
      assert post.topic.id == topic.id
      assert post.topic.forum.id == forum.id

      # The topic carries its author preloaded for the firehose broadcast.
      assert %{user: _} = post.topic
    end

    test "a signed-in actor creates a post attributed to the user",
         %{forum: forum, topic: topic} do
      user = confirmed_user_fixture()

      assert {:ok, %Post{} = post} =
               Posts.create_post(actor(user), forum.short_name, topic.slug, %{
                 "body" => "A logged-in reply"
               })

      assert post.user_id == user.id
      assert post.body == "A logged-in reply"
    end

    test "a regular actor cannot post in a locked topic", %{forum: forum, topic: topic} do
      # authorize(:create_post, topic) permits no rule on a locked topic, so a
      # regular actor is unauthorized after the load.
      moderator = moderator_user_fixture()

      {:ok, {_forum, _topic}} =
        Philomena.Topics.create_topic_lock(
          actor(moderator),
          forum.short_name,
          topic.slug,
          %{"lock_reason" => "Test lock"}
        )

      assert Posts.create_post(actor(confirmed_user_fixture()), forum.short_name, topic.slug, %{
               "body" => "Reply to a locked topic"
             }) ==
               {:error, :unauthorized}
    end

    test "an unknown topic in a real forum is not found", %{forum: forum} do
      assert Posts.create_post(
               actor(confirmed_user_fixture()),
               forum.short_name,
               "nonexistent-topic",
               %{"body" => "Reply to nothing"}
             ) ==
               {:error, :not_found}
    end

    test "a blank body is a rejected insert carrying the forum and topic",
         %{forum: forum, topic: topic} do
      assert {:error, %Ecto.Changeset{data: %Post{} = returned}} =
               Posts.create_post(actor(confirmed_user_fixture()), forum.short_name, topic.slug, %{
                 "body" => ""
               })

      assert returned.topic.id == topic.id
      assert returned.topic.forum.id == forum.id

      # No reply was inserted beyond the topic's own first post.
      assert Repo.aggregate(from(p in Post, where: p.topic_id == ^topic.id), :count) == 1
    end

    test "an approved post increments the author's forum posts_count by one",
         %{forum: forum, topic: topic} do
      # A fresh confirmed user's plain (link-free) reply is auto-approved, so the
      # post-insert bookkeeping bumps the author's forum post total.
      author = confirmed_user_fixture()
      before = Repo.get!(User, author.id).posts_count

      assert {:ok, post} =
               Posts.create_post(actor(author), forum.short_name, topic.slug, %{
                 "body" => "A trustworthy reply"
               })

      assert post.approved
      assert Repo.get!(User, author.id).posts_count == before + 1
    end

    test "a withheld post does not increment the author's forum posts_count and is reported",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      before = Repo.get!(User, author.id).posts_count
      approval_rule_fixture()

      assert {:ok, post} =
               Posts.create_post(actor(author), forum.short_name, topic.slug, %{
                 "body" => "A reply containing https://spam.example/"
               })

      refute post.approved
      assert Repo.get!(User, author.id).posts_count == before
      assert Repo.aggregate(from(r in Report, where: r.post_id == ^post.id), :count) == 1
    end

    test "an over-limit actor is rate limited and no post is created",
         %{forum: forum, topic: topic} do
      # The :post_create counter is primed past the limit, so the rate check
      # (after write-access, before the topic load and insert) refuses the write.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :post_create)

      assert Posts.create_post(actor, forum.short_name, topic.slug, %{"body" => "A reply"}) ==
               {:error, :rate_limited}

      # Only the topic's own first post remains.
      assert Repo.aggregate(from(p in Post, where: p.topic_id == ^topic.id), :count) == 1
    end

    test "a successful create records the counter", %{forum: forum, topic: topic} do
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :post_create)

      assert {:ok, %Post{}} =
               Posts.create_post(actor, forum.short_name, topic.slug, %{"body" => "A reply"})

      assert rate_limit_count(actor, :post_create) == "1"
    end

    test "the rate check precedes the topic load: over-limit against an unknown forum is still rate limited" do
      # show_forum_topic runs after the rate check, so an over-limit actor gets
      # :rate_limited rather than the :unauthorized a missing forum yields.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :post_create)

      assert Posts.create_post(actor, "nonexistent", "whatever", %{"body" => "Hi"}) ==
               {:error, :rate_limited}
    end
  end

  describe "edit_post/4" do
    # This backs the edit form, so it refuses bans and then runs the same
    # load-and-authorize chain update_post/5 uses.

    test "a banned actor is rejected before any loading, even with an unknown forum" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Posts.edit_post(actor, "nonexistent", "whatever", "1") ==
               {:error, :ban}
    end

    test "the post's author loads the form, even without a fingerprint",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author)

      assert {:ok, %Ecto.Changeset{data: %Post{} = loaded} = changeset} =
               Posts.edit_post(
                 actor(author, fingerprint: nil),
                 forum.short_name,
                 topic.slug,
                 "#{post.id}"
               )

      assert loaded.id == post.id

      # The changeset is over the loaded post, driving the edit form.
      assert %Post{} = changeset.data
      assert changeset.data.id == post.id
    end

    test "another regular user cannot load the form", %{forum: forum, topic: topic} do
      post = post_fixture(topic, confirmed_user_fixture())

      assert Posts.edit_post(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               "#{post.id}"
             ) ==
               {:error, :unauthorized}
    end

    test "a moderator loads the form", %{forum: forum, topic: topic} do
      post = post_fixture(topic, confirmed_user_fixture())

      assert {:ok, %Ecto.Changeset{data: %Post{} = loaded}} =
               Posts.edit_post(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 "#{post.id}"
               )

      assert loaded.id == post.id
    end

    test "an unknown post id in a real topic is not found", %{forum: forum, topic: topic} do
      assert Posts.edit_post(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               "999999999"
             ) ==
               {:error, :not_found}
    end
  end

  describe "update_post_anonymous/5" do
    test "moderators can hide and reveal authors without changing the body", %{
      forum: forum,
      topic: topic
    } do
      post = post_fixture(topic, confirmed_user_fixture())
      moderator = moderator_user_fixture()

      assert {:ok, hidden} =
               Posts.update_post_anonymous(
                 actor(moderator),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{"anonymous" => "true", "body" => "replacement"}
               )

      assert hidden.anonymous
      assert Repo.reload!(post).body == post.body

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Topic.Post.Anonymous:update"

      assert log.subject_path ==
               "/forums/#{forum.short_name}/topics/#{topic.slug}?post_id=#{post.id}#post_#{post.id}"

      assert {:ok, _} =
               Posts.update_post_anonymous(
                 actor(moderator),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{anonymous: false}
               )

      refute Repo.reload!(post).anonymous
    end

    test "rejects authors, banned moderators and invalid values without logging", %{
      forum: forum,
      topic: topic
    } do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author)
      moderator = moderator_user_fixture()

      assert {:error, :unauthorized} =
               Posts.update_post_anonymous(
                 actor(author),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{anonymous: true}
               )

      assert {:error, :ban} =
               Posts.update_post_anonymous(
                 actor(moderator, ban: @ban),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{anonymous: true}
               )

      assert {:error, changeset} =
               Posts.update_post_anonymous(
                 actor(moderator),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{anonymous: "invalid"}
               )

      assert errors_on(changeset).anonymous == ["is invalid"]
      refute Repo.reload!(post).anonymous
      no_moderation_logs!()
    end
  end

  describe "update_post/5" do
    # This is a write, so it runs verify_write_access first (ban -> :ban), then
    # the same load-and-authorize chain edit_post/4 uses, then the edit
    # engine which records a version.

    test "a banned actor is rejected before any loading, even with an unknown forum" do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Posts.update_post(actor, "nonexistent", "whatever", "1", %{"body" => "Edited"}) ==
               {:error, :ban}
    end

    test "the author edits the body and a version is recorded",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author, %{"body" => "Original reply body"})

      assert {:ok, %Post{} = updated} =
               Posts.update_post(actor(author), forum.short_name, topic.slug, "#{post.id}", %{
                 "body" => "Original reply body plus an edit",
                 "edit_reason" => "typo"
               })

      assert updated.body == "Original reply body plus an edit"
      assert Repo.reload!(post).body == "Original reply body plus an edit"
      assert Repo.exists?(from v in PostVersion, where: v.post_id == ^post.id)

      assert {:ok, {_topic, _post, [%PostVersion{} = version]}} =
               Posts.list_post_history(actor(), forum.short_name, topic.slug, "#{post.id}")

      assert version.previous_body == "Original reply body"
    end

    test "editing an approved post into a withheld one decrements its count once and reports it",
         %{forum: forum, topic: topic} do
      approval_rule_fixture()
      author = confirmed_user_fixture()
      previous = Repo.reload!(topic).last_post_id
      post = post_fixture(topic, author, %{"body" => "An ordinary reply"})
      before = Repo.get!(User, author.id).posts_count

      assert {:ok, %Post{approved: false}} =
               Posts.update_post(actor(author), forum.short_name, topic.slug, post.id, %{
                 "body" => "Now containing https://spam.example/"
               })

      assert Repo.reload!(topic).last_post_id == previous
      assert Repo.reload!(forum).last_post_id == previous
      assert Repo.get!(User, author.id).posts_count == before - 1
      assert Repo.aggregate(from(r in Report, where: r.post_id == ^post.id), :count) == 1

      assert {:ok, %Post{approved: true}} =
               Posts.create_post_approve(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 post.id
               )

      assert Repo.get!(User, author.id).posts_count == before
    end

    test "unprivileged authors cannot edit or update a withheld post",
         %{forum: forum, topic: topic} do
      {post, author} = unapproved_post_fixture(topic)

      assert {:error, :unauthorized} =
               Posts.edit_post(actor(author), forum.short_name, topic.slug, post.id)

      assert {:error, :unauthorized} =
               Posts.update_post(actor(author), forum.short_name, topic.slug, post.id, %{
                 "body" => "No links here"
               })

      unchanged = Repo.reload!(post)
      assert unchanged.body == post.body
      refute unchanged.approved
    end

    test "a moderator editing the external link out of a withheld post approves it and restores its count",
         %{forum: forum, topic: topic} do
      {post, author} = unapproved_post_fixture(topic)
      approval = Repo.get_by!(Report, post_id: post.id, system: true)
      other = Philomena.ReportsFixtures.report_fixture(author, post_id: post.id)
      before = Repo.get!(User, author.id).posts_count

      assert {:ok, %Post{approved: true}} =
               Posts.update_post(
                 actor(moderator_user_fixture()),
                 forum.short_name,
                 topic.slug,
                 post.id,
                 %{"body" => "check this out"}
               )

      assert Repo.reload!(topic).last_post_id == post.id
      assert Repo.reload!(forum).last_post_id == post.id
      assert Repo.get!(User, author.id).posts_count == before + 1

      approval = Repo.reload!(approval)
      refute approval.open
      assert approval.state == "closed"
      assert Repo.reload!(other).open
    end

    test "another regular user cannot edit, leaving the body unchanged",
         %{forum: forum, topic: topic} do
      post = post_fixture(topic, confirmed_user_fixture(), %{"body" => "Original reply body"})

      assert Posts.update_post(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               "#{post.id}",
               %{"body" => "Hijacked"}
             ) ==
               {:error, :unauthorized}

      assert Repo.reload!(post).body == "Original reply body"
    end

    test "a blank body is a rejected changeset carrying the loaded post",
         %{forum: forum, topic: topic} do
      author = confirmed_user_fixture()
      post = post_fixture(topic, author, %{"body" => "Original reply body"})

      assert {:error, %Ecto.Changeset{data: %Post{} = returned}} =
               Posts.update_post(actor(author), forum.short_name, topic.slug, "#{post.id}", %{
                 "body" => ""
               })

      assert returned.id == post.id
      assert Repo.reload!(post).body == "Original reply body"
    end

    test "an unknown post id in a real topic is not found", %{forum: forum, topic: topic} do
      assert Posts.update_post(
               actor(confirmed_user_fixture()),
               forum.short_name,
               topic.slug,
               "999999999",
               %{"body" => "Edited"}
             ) ==
               {:error, :not_found}
    end
  end

  describe "event publication" do
    test "create_post/4 broadcasts the created post with its topic and public forum for a verified user",
         %{forum: forum, topic: topic} do
      with_subscription(fn ->
        assert {:ok, %Post{} = post} =
                 Posts.create_post(
                   actor(verified_user_fixture()),
                   forum.short_name,
                   topic.slug,
                   %{"body" => "Broadcast reply"}
                 )

        post_id = post.id
        topic_id = topic.id
        forum_id = forum.id

        assert_receive %Events.PostCreate{
          post: %Post{id: ^post_id},
          topic: %{id: ^topic_id},
          forum: %Forum{id: ^forum_id}
        }
      end)
    end

    test "create_post/4 does not broadcast an unapproved post",
         %{forum: forum, topic: topic} do
      approval_rule_fixture()

      with_subscription(fn ->
        assert {:ok, %Post{} = post} =
                 Posts.create_post(
                   actor(confirmed_user_fixture()),
                   forum.short_name,
                   topic.slug,
                   %{"body" => "Check this out https://example.com/"}
                 )

        post_id = post.id
        topic_id = topic.id
        forum_id = forum.id

        refute_receive %Events.PostCreate{
          post: %Post{id: ^post_id},
          topic: %{id: ^topic_id},
          forum: %Forum{id: ^forum_id}
        }
      end)
    end

    test "create_post/4 does not broadcast for a staff-only forum" do
      forum = forum_fixture(access_level: "staff")
      topic = topic_fixture(forum)
      topic_id = topic.id

      with_subscription(fn ->
        assert {:ok, %Post{}} =
                 Posts.create_post(
                   actor(moderator_user_fixture(verified: true)),
                   forum.short_name,
                   topic.slug,
                   %{"body" => "Non-broadcasted reply"}
                 )

        refute_receive %Events.PostCreate{topic: %Topic{id: ^topic_id}}
      end)
    end
  end
end
