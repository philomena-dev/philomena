defmodule Philomena.CommentsTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.FiltersFixtures
  import Philomena.ImagesFixtures
  import Philomena.ReportsFixtures
  import Philomena.RulesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments
  alias Philomena.Events
  alias Philomena.Comments.Comment
  alias Philomena.Images.Image
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Reports.Report
  alias Philomena.Users.User

  @ban actor_ban()

  defp force_filter_for_image(user, image) do
    filter = system_filter_fixture(hidden_complex_str: "id:#{image.id}")

    user
    |> Ecto.Changeset.change(forced_filter_id: filter.id)
    |> Repo.update!()
  end

  describe "create_comment/3" do
    # A write taking an actor. It verifies write access first (ban -> :ban,
    # missing fingerprint -> :unauthorized), then authorizes the image.

    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "a banned actor is rejected", %{image: image} do
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Comments.create_comment(actor, image.id, %{"body" => "Hi"}) == {:error, :ban}
    end

    test "a forced-filter match is rejected before inserting", %{image: image} do
      user = force_filter_for_image(confirmed_user_fixture(), image)

      assert Comments.create_comment(actor(user), image.id, %{"body" => "Blocked"}) ==
               {:error, :forced_filter}

      assert Repo.aggregate(Comment, :count) == 0
    end

    test "an actor with no fingerprint is unauthorized, signed in or not", %{image: image} do
      signed_in = actor(confirmed_user_fixture(), fingerprint: nil)
      anonymous = actor(nil, fingerprint: nil)

      assert Comments.create_comment(signed_in, image.id, %{"body" => "Hi"}) ==
               {:error, :unauthorized}

      assert Comments.create_comment(anonymous, image.id, %{"body" => "Hi"}) ==
               {:error, :unauthorized}
    end

    test "a valid anonymous fingerprinted actor creates a comment with no author",
         %{image: image} do
      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(nil, ip: random_ip()), image.id, %{
                 "body" => "An anonymous comment"
               })

      assert comment.user_id == nil
      assert comment.body == "An anonymous comment"
      no_moderation_logs!()
    end

    test "a signed-in actor creates a comment attributed to the user", %{image: image} do
      user = confirmed_user_fixture()

      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(user), image.id, %{"body" => "A logged-in comment"})

      assert comment.user_id == user.id
      assert comment.body == "A logged-in comment"
      no_moderation_logs!()
    end

    test "an empty body is a creation failure, inserting nothing", %{image: image} do
      assert {:error, {_image, _changeset}} =
               Comments.create_comment(actor(confirmed_user_fixture()), image.id, %{"body" => ""})

      # The insert and its image comment-count bump are rolled back together.
      assert Repo.get!(Image, image.id).comments_count == 0
    end

    test "an untrusted author's link to this site stays approved", %{image: image} do
      [domain | _] = String.split(Application.get_env(:philomena, :site_domains), ",")

      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(confirmed_user_fixture()), image.id, %{
                 "body" => "see https://#{domain}/images/1"
               })

      assert comment.approved
    end

    test "an approved comment increments the author's comments_count by one", %{image: image} do
      author = confirmed_user_fixture()
      before = Repo.get!(User, author.id).comments_count

      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(author), image.id, %{
                 "body" => "A trustworthy comment"
               })

      assert comment.approved
      assert Repo.get!(User, author.id).comments_count == before + 1
    end

    test "a withheld comment does not increment the author's comments_count and is reported",
         %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)
      before = Repo.get!(User, author.id).comments_count

      refute comment.approved
      assert Repo.get!(User, author.id).comments_count == before
      assert Repo.aggregate(from(r in Report, where: r.comment_id == ^comment.id), :count) == 1
    end

    test "an over-limit actor is rate limited and no comment is created", %{image: image} do
      # The :comment_create counter is primed past the limit, so the rate check
      # (after write-access, before the insert) refuses the write.
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :comment_create)

      assert Comments.create_comment(actor, image.id, %{"body" => "Hi"}) ==
               {:error, :rate_limited}

      # The comment and its image comment-count bump never happened.
      assert Repo.get!(Image, image.id).comments_count == 0
    end

    test "a successful create records the counter", %{image: image} do
      actor = actor(confirmed_user_fixture())
      track_rate_limit(actor, :comment_create)

      assert {:ok, %Comment{}} = Comments.create_comment(actor, image.id, %{"body" => "Hi"})
      assert rate_limit_count(actor, :comment_create) == "1"
    end

    test "an invalid comment does not consume the rate limit", %{image: image} do
      actor = actor(confirmed_user_fixture())
      exceed_rate_limit(actor, :comment_create)

      assert {:error, {%Image{}, %Ecto.Changeset{}}} =
               Comments.create_comment(actor, image.id, %{"body" => ""})

      assert rate_limit_count(actor, :comment_create) == "2"
    end
  end

  describe "edit_comment/3" do
    # Backs the edit form, so it refuses bans before loading and authorizing
    # the comment for :edit.

    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "a banned actor is rejected", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture())
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Comments.edit_comment(actor, image.id, "#{comment.id}") == {:error, :ban}
    end

    test "the author loads the form, even without a fingerprint", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "My comment"})

      assert {:ok, %Ecto.Changeset{} = changeset} =
               Comments.edit_comment(actor(author, fingerprint: nil), image.id, "#{comment.id}")

      assert changeset.data.id == comment.id

      # The changeset is over the loaded comment, driving the edit form.
      assert %Comment{} = changeset.data
      assert changeset.data.id == comment.id
    end

    test "the edit form rejects an image matching the author's forced filter", %{image: image} do
      user = confirmed_user_fixture()
      comment = comment_fixture(image, user)
      user = force_filter_for_image(user, image)

      assert Comments.edit_comment(actor(user), image.id, comment.id) ==
               {:error, :forced_filter}
    end

    test "another regular user cannot load the form", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture())

      assert Comments.edit_comment(
               actor(confirmed_user_fixture()),
               image.id,
               "#{comment.id}"
             ) ==
               {:error, :unauthorized}
    end

    test "a moderator loads the form", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture())

      assert {:ok, %Ecto.Changeset{} = changeset} =
               Comments.edit_comment(
                 actor(moderator_user_fixture()),
                 image.id,
                 "#{comment.id}"
               )

      assert changeset.data.id == comment.id
    end

    test "an unknown comment id is not found", %{image: image} do
      assert Comments.edit_comment(
               actor(confirmed_user_fixture()),
               image.id,
               "999999999"
             ) ==
               {:error, :not_found}
    end
  end

  describe "update_comment_anonymous/4" do
    test "moderators can hide and reveal authors without changing the body" do
      image = image_with_unique_tag_fixture()
      comment = comment_fixture(image, confirmed_user_fixture())
      moderator = moderator_user_fixture()

      assert {:ok, hidden} =
               Comments.update_comment_anonymous(actor(moderator), image.id, comment.id, %{
                 "anonymous" => "true",
                 "body" => "replacement"
               })

      assert hidden.anonymous
      assert Repo.reload!(comment).body == comment.body

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Image.Comment.Anonymous:update"
      assert log.subject_path == "/images/#{image.id}#comment_#{comment.id}"

      assert {:ok, _} =
               Comments.update_comment_anonymous(actor(moderator), image.id, comment.id, %{
                 anonymous: false
               })

      refute Repo.reload!(comment).anonymous
    end

    test "rejects authors, banned moderators and invalid values without logging" do
      image = image_with_unique_tag_fixture()
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author)
      moderator = moderator_user_fixture()

      assert {:error, :unauthorized} =
               Comments.update_comment_anonymous(actor(author), image.id, comment.id, %{
                 anonymous: true
               })

      assert {:error, :ban} =
               Comments.update_comment_anonymous(
                 actor(moderator, ban: @ban),
                 image.id,
                 comment.id,
                 %{anonymous: true}
               )

      assert {:error, changeset} =
               Comments.update_comment_anonymous(actor(moderator), image.id, comment.id, %{
                 anonymous: "invalid"
               })

      assert errors_on(changeset).anonymous == ["is invalid"]
      refute Repo.reload!(comment).anonymous
      no_moderation_logs!()
    end
  end

  describe "update_comment/4" do
    # A write, so it runs the write-access check first (ban -> :ban), then the
    # same load-and-authorize chain as the edit form, then the edit engine which
    # records a version.

    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "a banned actor is rejected", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture())
      actor = actor(confirmed_user_fixture(), ban: @ban)

      assert Comments.update_comment(actor, image, "#{comment.id}", %{"body" => "Edited"}) ==
               {:error, :ban}
    end

    test "the author edits the body and the comment is marked edited", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "Original comment body"})

      assert {:ok, {_image, %Comment{} = updated}} =
               Comments.update_comment(actor(author), image.id, "#{comment.id}", %{
                 "body" => "Original comment body plus an edit",
                 "edit_reason" => "typo"
               })

      assert updated.body == "Original comment body plus an edit"
      assert updated.edited_at != nil

      reloaded = Repo.reload!(comment)
      assert reloaded.body == "Original comment body plus an edit"
      assert reloaded.edited_at != nil
      no_moderation_logs!()
    end

    test "editing an approved comment into a withheld one decrements its count once and reports it",
         %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "An ordinary comment"})
      before = Repo.get!(User, author.id).comments_count
      approval_rule_fixture()

      assert {:ok, {_image, %Comment{approved: false}}} =
               Comments.update_comment(actor(author), image.id, comment.id, %{
                 "body" => "Now containing https://spam.example/"
               })

      assert Repo.get!(User, author.id).comments_count == before - 1
      assert Repo.aggregate(from(r in Report, where: r.comment_id == ^comment.id), :count) == 1

      assert {:ok, %Comment{approved: true}} =
               Comments.create_comment_approve(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id
               )

      assert Repo.get!(User, author.id).comments_count == before
    end

    test "unprivileged authors cannot edit or update a withheld comment",
         %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)

      assert {:error, :unauthorized} = Comments.edit_comment(actor(author), image.id, comment.id)

      assert {:error, :unauthorized} =
               Comments.update_comment(actor(author), image.id, comment.id, %{
                 "body" => "No links here"
               })

      unchanged = Repo.reload!(comment)
      assert unchanged.body == comment.body
      refute unchanged.approved
    end

    test "a moderator editing the external link out of a withheld comment approves it and restores its count",
         %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)
      approval = Repo.get_by!(Report, comment_id: comment.id, system: true)
      other = report_fixture(author, comment_id: comment.id)
      before = Repo.get!(User, author.id).comments_count

      assert {:ok, {_image, %Comment{approved: true}}} =
               Comments.update_comment(actor(moderator_user_fixture()), image.id, comment.id, %{
                 "body" => "No links here"
               })

      assert Repo.get!(User, author.id).comments_count == before + 1

      approval = Repo.reload!(approval)
      refute approval.open
      assert approval.state == "closed"
      assert Repo.reload!(other).open
    end

    test "a forced-filter match prevents an update", %{image: image} do
      user = confirmed_user_fixture()
      comment = comment_fixture(image, user, %{"body" => "Original"})
      user = force_filter_for_image(user, image)

      assert Comments.update_comment(actor(user), image.id, comment.id, %{"body" => "Changed"}) ==
               {:error, :forced_filter}

      assert Repo.reload!(comment).body == "Original"
    end

    test "another regular user cannot edit, leaving the body unchanged", %{image: image} do
      comment =
        comment_fixture(image, confirmed_user_fixture(), %{"body" => "Original comment body"})

      assert Comments.update_comment(
               actor(confirmed_user_fixture()),
               image.id,
               "#{comment.id}",
               %{"body" => "Hijacked"}
             ) ==
               {:error, :unauthorized}

      assert Repo.reload!(comment).body == "Original comment body"
    end

    test "a moderator and a comment assistant edit another user's comment", %{image: image} do
      comment = comment_fixture(image, confirmed_user_fixture(), %{"body" => "Original"})

      for staff <- [moderator_user_fixture(), role_assistant_fixture("Comment")] do
        body = "Edited by #{staff.role}"

        assert {:ok, {_image, %Comment{body: ^body}}} =
                 Comments.update_comment(actor(staff), image.id, comment.id, %{"body" => body})

        assert Repo.reload!(comment).body == body
      end
    end

    test "a blank body is a rejected changeset carrying the loaded comment", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "Original comment body"})

      assert {:error, %Ecto.Changeset{} = changeset} =
               Comments.update_comment(actor(author), image.id, "#{comment.id}", %{"body" => ""})

      assert changeset.data.id == comment.id
      assert Repo.reload!(comment).body == "Original comment body"
    end

    test "an unknown comment id is not found", %{image: image} do
      assert Comments.update_comment(
               actor(confirmed_user_fixture()),
               image,
               "999999999",
               %{"body" => "Edited"}
             ) ==
               {:error, :not_found}
    end
  end

  describe "parent-scoped request services" do
    test "reject every comment operation when the route image does not own the comment" do
      moderator = moderator_user_fixture()
      moderator_actor = actor(moderator)
      image = image_with_unique_tag_fixture()
      other_image = image_with_unique_tag_fixture()
      comment = comment_fixture(image, confirmed_user_fixture(), %{"body" => "Unchanged"})

      assert Comments.show_comment(moderator_actor, other_image, comment.id) ==
               {:error, :not_found}

      assert Comments.edit_comment(moderator_actor, other_image, comment.id) ==
               {:error, :not_found}

      assert Comments.update_comment(
               moderator_actor,
               other_image,
               comment.id,
               %{"body" => "Changed"}
             ) == {:error, :not_found}

      assert Comments.list_comment_history(moderator_actor, other_image.id, comment.id) ==
               {:error, :not_found}

      assert Comments.load_report_target(moderator_actor, other_image.id, comment.id) ==
               {:error, :not_found}

      assert Comments.create_comment_hide(
               moderator_actor,
               other_image.id,
               comment.id,
               %{"deletion_reason" => "Spam"}
             ) == {:error, :not_found}

      assert Comments.delete_comment_hide(moderator_actor, other_image.id, comment.id) ==
               {:error, :not_found}

      assert Comments.create_comment_delete(moderator_actor, other_image.id, comment.id) ==
               {:error, :not_found}

      assert Comments.create_comment_approve(moderator_actor, other_image.id, comment.id) ==
               {:error, :not_found}

      unchanged = Repo.reload!(comment)
      assert unchanged.body == "Unchanged"
      refute unchanged.hidden_from_users
      refute unchanged.destroyed_content
      assert Repo.aggregate(ModerationLog, :count) == 0
    end
  end

  describe "event publication" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "create_comment/3 broadcasts the created comment", %{image: image} do
      approval_rule_fixture()

      :ok = Events.subscribe_events()

      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(confirmed_user_fixture()), image.id, %{
                 "body" => "Broadcast comment"
               })

      comment_id = comment.id
      assert_receive %Events.CommentCreate{comment: %Comment{id: ^comment_id}}
    end

    test "create_comment/3 does not broadcast an unapproved comment", %{image: image} do
      approval_rule_fixture()

      :ok = Events.subscribe_events()

      assert {:ok, %Comment{} = comment} =
               Comments.create_comment(actor(confirmed_user_fixture()), image.id, %{
                 "body" => "Check this out https://example.com"
               })

      comment_id = comment.id
      refute_receive %Events.CommentUpdate{comment: %Comment{id: ^comment_id}}
    end

    test "update_comment/4 broadcasts the updated comment", %{image: image} do
      approval_rule_fixture()

      author = confirmed_user_fixture()
      comment = comment_fixture(image, author)
      :ok = Events.subscribe_events()

      assert {:ok, {_image, %Comment{} = updated}} =
               Comments.update_comment(actor(author), image.id, comment.id, %{
                 "body" => "Broadcast updated comment"
               })

      comment_id = updated.id

      assert_receive %Events.CommentUpdate{
        comment: %Comment{id: ^comment_id, body: "Broadcast updated comment"}
      }
    end

    test "update_comment/4 does not broadcast an unapproved comment", %{image: image} do
      approval_rule_fixture()

      author = confirmed_user_fixture()
      comment = comment_fixture(image, author)
      :ok = Events.subscribe_events()

      assert {:ok, {_image, %Comment{} = updated}} =
               Comments.update_comment(actor(author), image.id, comment.id, %{
                 "body" => "Check this out https://example.com"
               })

      comment_id = updated.id
      refute_receive %Events.CommentUpdate{comment: %Comment{id: ^comment_id}}
    end
  end
end
