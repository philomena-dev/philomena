defmodule Philomena.Comments.ModerationTest do
  use Philomena.DataCase, async: true

  import Philomena.ModerationLogHelpers
  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.ImagesFixtures
  import Philomena.ReportsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments
  alias Philomena.Comments.Comment
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Reports.Report
  alias Philomena.Users.User

  describe "create_comment_approve/3" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "denies an anonymous actor", %{image: image} do
      {comment, _author} = unapproved_comment_fixture(image)

      assert Comments.create_comment_approve(actor(), "#{image.id}", "#{comment.id}") ==
               {:error, :unauthorized}

      refute Repo.reload!(comment).approved
      no_moderation_logs!()
    end

    test "denies a regular user", %{image: image} do
      {comment, _author} = unapproved_comment_fixture(image)

      assert Comments.create_comment_approve(
               actor(confirmed_user_fixture()),
               "#{image.id}",
               "#{comment.id}"
             ) ==
               {:error, :unauthorized}

      refute Repo.reload!(comment).approved
      no_moderation_logs!()
    end

    test "a moderator approves the comment, which is returned approved", %{image: image} do
      {comment, _author} = unapproved_comment_fixture(image)
      moderator = moderator_user_fixture()

      assert {:ok, %Comment{} = approved} =
               Comments.create_comment_approve(actor(moderator), "#{image.id}", "#{comment.id}")

      assert approved.id == comment.id
      assert approved.approved

      assert Repo.reload!(comment).approved
    end

    test "the moderation log names the image and comment exactly", %{image: image} do
      {comment, _author} = unapproved_comment_fixture(image)
      moderator = moderator_user_fixture()

      assert {:ok, _} =
               Comments.create_comment_approve(actor(moderator), "#{image.id}", "#{comment.id}")

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Image.Comment.Approve:create"
      assert log.body == "Approved comment on image #{image.id}"
      assert log.subject_path == "/images/#{image.id}#comment_#{comment.id}"
    end

    test "approving increments the author's comments_count by one", %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)
      before = Repo.get!(User, author.id).comments_count

      assert {:ok, _} =
               Comments.create_comment_approve(
                 actor(moderator_user_fixture()),
                 "#{image.id}",
                 "#{comment.id}"
               )

      assert Repo.get!(User, author.id).comments_count == before + 1
    end

    test "approving closes only the comment's approval reports", %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)
      moderator = moderator_user_fixture()
      approval = Repo.get_by!(Report, comment_id: comment.id, system: true, open: true)
      other = report_fixture(author, comment_id: comment.id)

      assert {:ok, %Comment{approved: true}} =
               Comments.create_comment_approve(actor(moderator), image.id, comment.id)

      assert %Report{open: false, state: "closed", admin_id: admin_id} = Repo.reload!(approval)
      assert admin_id == moderator.id
      assert %Report{open: true, state: "open", admin_id: nil} = Repo.reload!(other)
    end

    # Repeated approval fails and does not increment the author's count a second time.
    test "approving an already-approved comment fails", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "A perfectly ordinary comment"})
      assert comment.approved

      before = Repo.get!(User, author.id).comments_count

      assert {:error, _changeset} =
               Comments.create_comment_approve(
                 actor(moderator_user_fixture()),
                 "#{image.id}",
                 "#{comment.id}"
               )

      assert Repo.get!(User, author.id).comments_count == before
      refute Repo.exists?(ModerationLog)
    end

    test "a well-formed id naming no row is not found", %{image: image} do
      assert Comments.create_comment_approve(
               actor(moderator_user_fixture()),
               image.id,
               "999999999"
             ) == {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found", %{image: image} do
      assert Comments.create_comment_approve(actor(moderator_user_fixture()), image.id, "abc") ==
               {:error, :not_found}

      no_moderation_logs!()
    end
  end

  describe "create_comment_delete/3" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "denies an anonymous actor, leaving the body intact", %{image: image} do
      comment = visible_comment(image)

      assert Comments.create_comment_delete(actor(), image.id, comment.id) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(comment)
      assert reloaded.body == "Rule-breaking comment"
      refute reloaded.destroyed_content
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the body intact", %{image: image} do
      comment = visible_comment(image)

      assert Comments.create_comment_delete(actor(confirmed_user_fixture()), image.id, comment.id) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(comment)
      assert reloaded.body == "Rule-breaking comment"
      refute reloaded.destroyed_content
      no_moderation_logs!()
    end

    test "a moderator destroys the comment, emptying its body", %{image: image} do
      comment = already_hidden_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, %Comment{} = destroyed} =
               Comments.create_comment_delete(actor(moderator), image.id, comment.id)

      assert destroyed.id == comment.id

      # The destroy engine blanks the body and marks the content destroyed. It
      # requires but does not touch the comment's hidden/deletion_reason fields.
      reloaded = Repo.reload!(comment)
      assert reloaded.body == ""
      assert reloaded.destroyed_content
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    test "destroys an already-hidden comment, keeping its hidden flag and reason",
         %{image: image} do
      comment = already_hidden_comment(image)

      no_moderation_logs!()

      assert {:ok, %Comment{}} =
               Comments.create_comment_delete(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id
               )

      reloaded = Repo.reload!(comment)
      assert reloaded.body == ""
      assert reloaded.destroyed_content
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"

      assert {:error, %Ecto.Changeset{} = changeset} =
               Comments.create_comment_delete(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id
               )

      reloaded = Repo.reload!(comment)
      assert %{destroyed_content: ["has already been destroyed"]} = errors_on(changeset)
      assert reloaded.body == ""
      assert reloaded.destroyed_content
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    test "fails to destroy a visible comment", %{image: image} do
      comment = visible_comment(image)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Comments.create_comment_delete(actor(admin_user_fixture()), image.id, comment.id)

      no_moderation_logs!()

      reloaded = Repo.reload!(comment)

      assert %{destroyed_content: ["cannot be set while comment is visible"]} =
               errors_on(changeset)

      refute reloaded.body == ""
      refute reloaded.destroyed_content
      refute reloaded.hidden_from_users
      refute reloaded.deletion_reason == "Spam"
    end

    test "the moderation log names the image and comment exactly", %{image: image} do
      comment = already_hidden_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, _} = Comments.create_comment_delete(actor(moderator), image.id, comment.id)

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Image.Comment.Delete:create"
      assert log.body == "Destroyed comment on image #{image.id}"
      assert log.subject_path == "/images/#{image.id}#comment_#{comment.id}"
    end

    test "destroying decrements the author's comments_count by one", %{image: image} do
      author = confirmed_user_fixture()
      comment = comment_fixture(image, author, %{"body" => "Rule-breaking comment"})
      before = Repo.get!(User, author.id).comments_count

      assert {:ok, _} =
               Comments.create_comment_hide(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id,
                 %{
                   "deletion_reason" => "spam"
                 }
               )

      assert {:ok, _} =
               Comments.create_comment_delete(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id
               )

      assert Repo.get!(User, author.id).comments_count == before - 1
    end

    test "destroying a withheld comment does not decrement the author's comments_count",
         %{image: image} do
      {comment, author} = unapproved_comment_fixture(image)
      before = Repo.get!(User, author.id).comments_count

      refute comment.approved

      assert {:ok, _} =
               Comments.create_comment_hide(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id,
                 %{"deletion_reason" => "Spam"}
               )

      assert {:ok, _} =
               Comments.create_comment_delete(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id
               )

      assert Repo.get!(User, author.id).comments_count == before
    end

    test "a well-formed id naming no row is not found", %{image: image} do
      assert Comments.create_comment_delete(
               actor(moderator_user_fixture()),
               image.id,
               "999999999"
             ) == {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found", %{image: image} do
      assert Comments.create_comment_delete(actor(moderator_user_fixture()), image.id, "abc") ==
               {:error, :not_found}

      no_moderation_logs!()
    end
  end

  describe "create_comment_hide/4" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "denies an anonymous actor, leaving the comment visible", %{image: image} do
      comment = visible_comment(image)

      assert Comments.create_comment_hide(actor(), image.id, comment.id, %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :unauthorized}

      refute Repo.reload!(comment).hidden_from_users
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the comment visible", %{image: image} do
      comment = visible_comment(image)

      assert Comments.create_comment_hide(
               actor(confirmed_user_fixture()),
               image.id,
               comment.id,
               %{"deletion_reason" => "Spam"}
             ) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(comment)
      refute reloaded.hidden_from_users
      assert reloaded.deletion_reason == ""
      no_moderation_logs!()
    end

    test "a moderator hides the comment with the given reason", %{image: image} do
      comment = visible_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, %Comment{} = hidden} =
               Comments.create_comment_hide(actor(moderator), image.id, comment.id, %{
                 "deletion_reason" => "Spam"
               })

      assert hidden.id == comment.id
      assert hidden.hidden_from_users
      assert hidden.deletion_reason == "Spam"

      reloaded = Repo.reload!(comment)
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
    end

    test "closes reports by default and when close_reports is true", %{image: image} do
      moderator = moderator_user_fixture()

      for attrs <- [%{}, %{"close_reports" => "true"}] do
        comment = visible_comment(image)
        report = report_fixture(comment_id: comment.id)
        params = Map.put(attrs, "deletion_reason", "Spam")

        assert {:ok, _} =
                 Comments.create_comment_hide(actor(moderator), image.id, comment.id, params)

        assert Repo.reload!(comment).hidden_from_users

        closed = Repo.reload!(report)
        refute closed.open
        assert closed.state == "closed"
        assert closed.admin_id == moderator.id
      end
    end

    test "hides the comment and leaves reports open when close_reports is false", %{image: image} do
      moderator = moderator_user_fixture()
      comment = visible_comment(image)
      report = report_fixture(comment_id: comment.id)

      assert {:ok, _} =
               Comments.create_comment_hide(actor(moderator), image.id, comment.id, %{
                 "deletion_reason" => "Spam",
                 "close_reports" => "false"
               })

      assert Repo.reload!(comment).hidden_from_users
      assert %Report{open: true, state: "open", admin_id: nil} = Repo.reload!(report)
    end

    test "the moderation log names the image, comment, and reason exactly", %{image: image} do
      comment = visible_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, _} =
               Comments.create_comment_hide(actor(moderator), image.id, comment.id, %{
                 "deletion_reason" => "Spam"
               })

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Image.Comment.Hide:create"
      assert log.body == "Deleted comment on image #{image.id} (Spam)"
      assert log.subject_path == "/images/#{image.id}#comment_#{comment.id}"
    end

    test "a blank deletion reason is a rejected changeset carrying the loaded comment",
         %{image: image} do
      comment = visible_comment(image)

      assert {:error, %Ecto.Changeset{data: %Comment{} = returned}} =
               Comments.create_comment_hide(
                 actor(moderator_user_fixture()),
                 image.id,
                 comment.id,
                 %{
                   "deletion_reason" => ""
                 }
               )

      assert returned.id == comment.id
      refute Repo.reload!(comment).hidden_from_users
      no_moderation_logs!()
    end

    test "a well-formed id naming no row is not found", %{image: image} do
      assert Comments.create_comment_hide(
               actor(moderator_user_fixture()),
               image.id,
               "999999999",
               %{"deletion_reason" => "Spam"}
             ) == {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found", %{image: image} do
      assert Comments.create_comment_hide(actor(moderator_user_fixture()), image.id, "abc", %{
               "deletion_reason" => "Spam"
             }) ==
               {:error, :not_found}

      no_moderation_logs!()
    end
  end

  describe "delete_comment_hide/3" do
    setup do
      %{image: image_with_unique_tag_fixture()}
    end

    test "denies an anonymous actor, leaving the comment hidden", %{image: image} do
      comment = already_hidden_comment(image)

      assert Comments.delete_comment_hide(actor(), image.id, comment.id) ==
               {:error, :unauthorized}

      assert Repo.reload!(comment).hidden_from_users
      no_moderation_logs!()
    end

    test "denies a regular user, leaving the comment hidden", %{image: image} do
      comment = already_hidden_comment(image)

      assert Comments.delete_comment_hide(actor(confirmed_user_fixture()), image.id, comment.id) ==
               {:error, :unauthorized}

      reloaded = Repo.reload!(comment)
      assert reloaded.hidden_from_users
      assert reloaded.deletion_reason == "Spam"
      no_moderation_logs!()
    end

    test "a moderator restores the comment, clearing its hidden flag and reason",
         %{image: image} do
      comment = already_hidden_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, %Comment{} = restored} =
               Comments.delete_comment_hide(actor(moderator), image.id, comment.id)

      assert restored.id == comment.id
      refute restored.hidden_from_users
      assert restored.deletion_reason == ""

      reloaded = Repo.reload!(comment)
      refute reloaded.hidden_from_users
      assert reloaded.deletion_reason == ""
    end

    test "the moderation log names the image and comment exactly", %{image: image} do
      comment = already_hidden_comment(image)
      moderator = moderator_user_fixture()

      assert {:ok, _} = Comments.delete_comment_hide(actor(moderator), image.id, comment.id)

      log = Repo.one!(ModerationLog)
      assert log.user_id == moderator.id
      assert log.type == "Image.Comment.Hide:delete"
      assert log.body == "Restored comment on image #{image.id}"
      assert log.subject_path == "/images/#{image.id}#comment_#{comment.id}"
    end

    # The restore is an unconditional column write, so restoring a comment that
    # is not hidden succeeds and still writes a log.
    test "restoring a non-hidden comment succeeds and logs", %{image: image} do
      comment = visible_comment(image)
      refute comment.hidden_from_users

      assert {:ok, %Comment{} = restored} =
               Comments.delete_comment_hide(actor(moderator_user_fixture()), image.id, comment.id)

      refute restored.hidden_from_users

      log = Repo.one!(ModerationLog)
      assert log.type == "Image.Comment.Hide:delete"
      assert log.body == "Restored comment on image #{image.id}"
    end

    test "a well-formed id naming no row is not found", %{image: image} do
      assert Comments.delete_comment_hide(actor(moderator_user_fixture()), image.id, "999999999") ==
               {:error, :not_found}

      no_moderation_logs!()
    end

    test "an id that cannot name a row is not found", %{image: image} do
      assert Comments.delete_comment_hide(actor(moderator_user_fixture()), image.id, "abc") ==
               {:error, :not_found}

      no_moderation_logs!()
    end
  end

  describe "sequential comment erasure" do
    test "hides then destroys content, closes reports, and updates counters" do
      moderator = moderator_user_fixture()
      author = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      comment = comment_fixture(image, author, %{"body" => "Personal content"})
      report = report_fixture(confirmed_user_fixture(), comment_id: comment.id)
      moderator_actor = actor(moderator)

      author
      |> Ecto.Changeset.change(comments_count: 1)
      |> Repo.update!()

      assert Repo.reload!(image).comments_count == 1

      assert {:ok, _hidden} =
               Comments.create_comment_hide(
                 moderator_actor,
                 image.id,
                 comment.id,
                 %{"deletion_reason" => "Site abuse"}
               )

      assert {:ok, erased} = Comments.create_comment_delete(moderator_actor, image.id, comment.id)
      assert erased.hidden_from_users
      assert erased.destroyed_content
      assert erased.body == ""
      assert erased.deletion_reason == "Site abuse"
      assert Repo.reload!(image).comments_count == 0
      assert Repo.reload!(author).comments_count == 0

      closed_report = Repo.reload!(report)
      refute closed_report.open
      assert closed_report.state == "closed"
      assert Repo.aggregate(ModerationLog, :count) == 2
    end
  end
end
