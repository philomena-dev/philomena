defmodule Philomena.BackgroundJobsTest do
  use Philomena.DataCase, async: false
  import Ecto.Query

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images
  alias Philomena.Multi
  alias Philomena.Reports
  alias Philomena.Reports.Report
  alias Philomena.TagChanges
  alias Philomena.TagChanges.TagChange
  alias Philomena.Tags
  alias Philomena.Tags.Tag
  alias Philomena.Users
  alias Philomena.Users.User

  setup do
    reset_baseline_id()
  end

  defp reset_baseline_id do
    baseline_id = Repo.one(from job in Oban.Job, select: max(job.id)) || 0
    Process.put(:oban_test_baseline_id, baseline_id)
    :ok
  end

  defp assert_enqueued(queue, worker, arguments, count \\ 1) do
    baseline_id = Process.get(:oban_test_baseline_id)

    jobs =
      from(job in Oban.Job,
        where:
          job.queue == ^queue and job.worker == ^inspect(worker) and
            job.id > ^baseline_id,
        select: job.args
      )

    expected = stringify_keys(arguments)
    assert Enum.count(Repo.all(jobs), &(&1 == expected)) >= count
  end

  defp stringify_keys(value) when is_list(value), do: Enum.map(value, &stringify_keys/1)

  defp stringify_keys(value) when is_map(value) do
    Map.new(value, fn {key, value} -> {to_string(key), stringify_keys(value)} end)
  end

  defp stringify_keys(value), do: value

  describe "search indexing jobs" do
    test "persisted tag changes enqueue their generated id after commit" do
      user = confirmed_user_fixture()
      tags = "safe, background base one, background base two"
      image = image_fixture(tags: tags)
      reset_tag_change_limits(attribution(user))

      assert {:ok, _image} =
               Images.update_image_tags(actor(user), image.id, %{
                 "old_tag_input" => tags,
                 "tag_input" => "#{tags}, background added tag"
               })

      tag_change = Repo.get_by!(TagChange, image_id: image.id)

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "TagChanges",
        column: "id",
        condition: [tag_change.id]
      })
    end

    test "image uploader and anonymity changes enqueue the image's tag changes" do
      moderator = moderator_user_fixture()
      image = image_fixture()

      assert {:ok, _image} = Images.update_anonymous(actor(moderator), image.id, true)

      assert {:ok, _image} =
               Images.update_image_uploader(actor(moderator), image.id, %{
                 "username" => moderator.name
               })

      assert_enqueued(
        "indexing",
        Philomena.Workers.IndexJob,
        %{module: "TagChanges", column: "image_id", condition: [image.id]},
        2
      )
    end
  end

  describe "image processing jobs" do
    test "destroying a hidden image enqueues removal with its hidden key" do
      admin = admin_user_fixture()
      image = image_fixture()
      moderator = moderator_user_fixture()

      assert {:ok, image} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Rule #0"
               })

      assert {:ok, _} = Images.create_image_destroy(actor(admin), image.id)

      assert_enqueued("images", Philomena.Workers.ThumbnailVisibilityJob, %{
        action: "destroy",
        image_id: image.id,
        key: image.hidden_image_key
      })
    end

    test "hiding and restoring enqueue thumbnail moves with the original hidden key" do
      moderator = moderator_user_fixture()
      image = image_fixture()

      assert {:ok, hidden} =
               Images.create_image_hide(actor(moderator), image.id, %{
                 "deletion_reason" => "Rule #0"
               })

      assert_enqueued("images", Philomena.Workers.ThumbnailVisibilityJob, %{
        action: "hide",
        image_id: image.id,
        key: hidden.hidden_image_key
      })

      assert {:ok, _} = Images.delete_image_hide(actor(moderator), image.id)

      assert_enqueued("images", Philomena.Workers.ThumbnailVisibilityJob, %{
        action: "unhide",
        image_id: image.id,
        key: hidden.hidden_image_key
      })
    end

    test "repairs use the image queue for still images and the video queue for WebM" do
      moderator = moderator_user_fixture()
      image = image_fixture()
      video = image_fixture(image_mime_type: "video/webm", image_format: "webm")
      image_id = image.id
      video_id = video.id
      assert {:ok, repaired_image} = Images.create_image_repair(actor(moderator), image.id)
      assert {:ok, repaired_video} = Images.create_image_repair(actor(moderator), video.id)
      assert repaired_image.id == image.id
      assert repaired_video.id == video.id

      assert_enqueued("images", Philomena.Workers.ThumbnailJob, %{
        image_id: image_id,
        purge?: true
      })

      assert_enqueued("videos", Philomena.Workers.ThumbnailJob, %{
        image_id: video_id,
        purge?: true
      })
    end
  end

  describe "tag maintenance jobs" do
    test "delete, alias, unalias, and image reindex actions enqueue exact ids" do
      admin = admin_user_fixture()
      target = tag_fixture(name: "background target")
      delete_tag = tag_fixture(name: "background delete")
      alias_tag = tag_fixture(name: "background alias")
      target_id = target.id
      delete_tag_id = delete_tag.id
      alias_tag_id = alias_tag.id
      assert {:ok, %Tag{id: ^delete_tag_id}} = Tags.delete_tag(actor(admin), delete_tag.slug)

      assert {:ok, aliased} =
               Tags.update_tag_alias(actor(admin), alias_tag.slug, %{"target_tag" => target.name})

      finalized_alias = Repo.get!(Tag, alias_tag_id)
      Repo.update!(Ecto.Changeset.change(finalized_alias, aliased_tag_id: target_id))
      assert {:ok, %Tag{id: ^alias_tag_id}} = Tags.delete_tag_alias(actor(admin), aliased.slug)

      assert {:ok, %Tag{id: ^target_id}} =
               Tags.create_tag_reindex(actor(admin), target.slug)

      assert_enqueued("indexing", Philomena.Workers.TagDeleteJob, %{tag_id: delete_tag_id})

      assert_enqueued("indexing", Philomena.Workers.TagAliasJob, %{
        tag_id: alias_tag_id,
        target_tag_id: target_id
      })

      assert_enqueued("indexing", Philomena.Workers.TagReindexJob, %{tag_id: target_id}, 2)

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "Tags",
        column: "id",
        condition: [target_id]
      })
    end
  end

  describe "user maintenance jobs" do
    test "an account-only wipe reindexes the user without queuing attribution cleanup" do
      admin = admin_user_fixture()
      target = confirmed_user_fixture()

      assert {:ok, wiped} = Users.create_user_wipe(actor(admin), target.slug, :account)

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "Users",
        column: "id",
        condition: [target.id]
      })

      assert_enqueued("indexing", Philomena.Workers.UserWipeJob, %{user_id: target.id}, 0)

      assert_enqueued("indexing", Philomena.Workers.UserRenameJob, %{
        old_name: target.name,
        new_name: wiped.name
      })
    end

    test "vote, downvote, PII, rename, and erasure workflows enqueue exact arguments" do
      admin = admin_user_fixture()
      target = user_fixture(name: "background target")
      target_id = target.id
      assert {:ok, %User{id: ^target_id}} = Users.delete_user_downvotes(actor(admin), target.slug)
      assert {:ok, %User{id: ^target_id}} = Users.delete_user_votes(actor(admin), target.slug)

      assert {:ok, %User{id: ^target_id, name: wiped_name}} =
               Users.create_user_wipe(actor(admin), target.slug, :account_and_pii)

      assert_enqueued("indexing", Philomena.Workers.UserUnvoteJob, %{
        user_id: target_id,
        votes_and_faves_too?: false
      })

      assert_enqueued("indexing", Philomena.Workers.UserUnvoteJob, %{
        user_id: target_id,
        votes_and_faves_too?: true
      })

      assert_enqueued("indexing", Philomena.Workers.UserWipeJob, %{user_id: target_id})

      assert_enqueued("indexing", Philomena.Workers.UserRenameJob, %{
        old_name: target.name,
        new_name: wiped_name
      })

      old_name = admin.name
      assert {:ok, renamed_admin} = Users.update_name(actor(admin), %{"name" => "renamed admin"})
      new_name = renamed_admin.name
      admin_id = renamed_admin.id

      assert_enqueued("indexing", Philomena.Workers.UserRenameJob, %{
        old_name: old_name,
        new_name: new_name
      })

      target = Repo.reload!(target)
      assert {:ok, erased} = Users.create_user_erase(actor(renamed_admin), target.slug)
      erased_id = erased.id

      assert_enqueued("indexing", Philomena.Workers.UserEraseJob, %{
        user_id: target_id,
        moderator_id: admin_id
      })

      assert_enqueued("indexing", Philomena.Workers.UserRenameJob, %{
        old_name: target.name,
        new_name: erased.name
      })

      assert_enqueued(
        "indexing",
        Philomena.Workers.IndexJob,
        %{
          module: "Users",
          column: "id",
          condition: [erased_id]
        },
        2
      )
    end
  end

  describe "tag-change revert jobs" do
    test "full reverts carry each target and the moderator attribution" do
      moderator = moderator_user_fixture()
      target = confirmed_user_fixture()
      moderator_actor = actor(moderator)
      target_id = target.id

      attributes = %{
        ip: to_string(moderator_actor.ip),
        fingerprint: moderator_actor.fingerprint,
        user_id: moderator.id,
        batch_size: 100
      }

      assert {:ok, %User{id: ^target_id}} =
               TagChanges.create_user_tag_change_revert(moderator_actor, target.slug)

      assert {:ok, "203.0.113.9"} =
               TagChanges.create_ip_tag_change_revert(moderator_actor, "203.0.113.9")

      assert {:ok, "c1774"} =
               TagChanges.create_fingerprint_tag_change_revert(moderator_actor, "c1774")

      assert_enqueued("indexing", Philomena.Workers.TagChangeRevertJob, %{
        user_id: target_id,
        attributes: attributes
      })

      assert_enqueued("indexing", Philomena.Workers.TagChangeRevertJob, %{
        ip: "203.0.113.9",
        attributes: attributes
      })

      assert_enqueued("indexing", Philomena.Workers.TagChangeRevertJob, %{
        fingerprint: "c1774",
        attributes: attributes
      })
    end
  end

  describe "report jobs" do
    test "reopening a report enqueues its id after commit" do
      report = Philomena.ReportsFixtures.report_fixture(image_id: image_fixture().id)
      moderator = actor(moderator_user_fixture())
      assert {:ok, _} = Reports.create_report_close(moderator, report.id)
      reset_baseline_id()

      assert {:ok, _} = Reports.delete_report_close(moderator, report.id)

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "Reports",
        column: "id",
        condition: [report.id]
      })
    end

    test "closing a report enqueues its id after commit" do
      image = image_fixture()
      reporter = confirmed_user_fixture()
      moderator = moderator_user_fixture()
      report = Philomena.ReportsFixtures.report_fixture(reporter, %{}, image_id: image.id)
      report_id = report.id

      assert {:ok, %Report{id: ^report_id}} =
               Reports.create_report_close(actor(moderator), report_id)

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "Reports",
        column: "id",
        condition: [report_id]
      })
    end

    test "bulk report closure enqueues the returned id list" do
      image = image_fixture()
      reporter = confirmed_user_fixture()
      moderator = moderator_user_fixture()
      report = Philomena.ReportsFixtures.report_fixture(reporter, %{}, image_id: image.id)

      assert {:ok, %{reports: {1, [report_id]}}} =
               Multi.new()
               |> Reports.put_close_reports(:reports, moderator, image_id: image.id)
               |> Multi.transact()

      assert report_id == report.id

      assert_enqueued("indexing", Philomena.Workers.IndexJob, %{
        module: "Reports",
        column: "id",
        condition: [report_id]
      })
    end
  end
end
