defmodule Philomena.DataExportsTest do
  use Philomena.DataCase, async: false
  use Patch

  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.CommissionsFixtures
  import Philomena.DnpEntriesFixtures
  import Philomena.DonationsFixtures
  import Philomena.FiltersFixtures
  import Philomena.ForumsFixtures
  import Philomena.ImagesFixtures
  import Philomena.ReportsFixtures
  import Philomena.TagsFixtures
  import Philomena.TopicsFixtures
  import Philomena.UserIpsFixtures
  import Philomena.UsersFixtures

  alias Philomena.DataExports
  alias Philomena.Images
  alias Philomena.PollVotes
  alias Philomena.UserFingerprints

  describe "create_export/1" do
    test "rejects anonymous actors and missing accounts" do
      assert DataExports.create_export(actor()) == {:error, :unauthorized}
      missing = %{confirmed_user_fixture() | id: -1}
      assert DataExports.create_export(actor(missing)) == {:error, :not_found}
    end

    @tag :tmp_dir
    test "reports a write failure if the ZIP writer cannot open the path", %{tmp_dir: dir} do
      user = confirmed_user_fixture()
      patch(Briefly, :create, {:ok, dir})

      assert DataExports.create_export(actor(user)) == {:error, :write_failed}
    end

    test "exports only the account's allowed fields, settings and activity" do
      user = confirmed_user_fixture()
      other = confirmed_user_fixture()
      user_ip_fixture(user)
      user_ip_fixture(other, "203.0.113.2")
      donation_fixture(user, %{"amount" => "12.34"})
      donation_fixture(other)

      files = export(user)

      assert files["users.jsonl"] == [
               %{
                 "created_at" => DateTime.to_iso8601(user.created_at),
                 "name" => user.name,
                 "email" => user.email,
                 "description" => user.description,
                 "current_filter_id" => user.current_filter_id,
                 "personal_title" => user.personal_title
               }
             ]

      assert [%{"images_per_page" => 15, "anonymous_by_default" => false}] =
               files["user_settings.jsonl"]

      assert [%{"ip" => "203.0.113.1", "uses" => 1}] = files["user_ips.jsonl"]
      assert [%{"amount" => "12.34", "fee" => nil}] = files["donations.jsonl"]
      assert files["comments.jsonl"] == []
    end

    test "keeps arrays intact and scopes DNP entries by requesting user" do
      user = confirmed_user_fixture()
      tag = tag_fixture()
      tag_id = tag.id
      filter_fixture(user, hidden_tag_list: tag.name)
      commission_fixture(user, categories: ["Comics", "Safe"])
      dnp_entry_fixture(user, tag)
      dnp_entry_fixture(confirmed_user_fixture(), tag_fixture())

      files = export(user)

      assert [%{"hidden_tag_ids" => [^tag_id], "spoilered_tag_ids" => []}] =
               files["filters.jsonl"]

      assert [%{"categories" => ["Comics", "Safe"]}] = files["commissions.jsonl"]
      assert [%{"tag_id" => ^tag_id}] = files["dnp_entries.jsonl"]
    end

    test "exports each fingerprint once across database batches" do
      user = confirmed_user_fixture()
      now = DateTime.utc_now(:second)
      fingerprints = Enum.map(1..1001, &"c#{&1}")
      usage = Map.new(fingerprints, &{{user.id, &1}, now})
      :ok = UserFingerprints.persist_usage_batch(usage)

      rows = export(user)["user_fingerprints.jsonl"]
      assert Enum.sort(Enum.map(rows, & &1["fingerprint"])) == Enum.sort(fingerprints)
    end

    test "includes authored content and interactions without other users' rows" do
      user = confirmed_user_fixture()
      other = confirmed_user_fixture()
      image = image_fixture(user_id: user.id, description: "My upload")
      target = image_fixture(user_id: other.id)
      target_id = target.id
      comment_fixture(target, user, %{"body" => "First line\nSecond line"})
      comment_fixture(image, user, %{"body" => "Another comment"})
      comment_fixture(image, other)
      report_fixture(user, image_id: target.id)
      {:ok, _} = Images.create_image_fave(actor(user), target.id)
      {:ok, _} = Images.create_image_fave(actor(other), image.id)

      files = export(user)

      assert [%{"description" => "My upload", "ip" => "203.0.113.1"}] = files["images.jsonl"]

      assert Enum.sort(Enum.map(files["comments.jsonl"], & &1["body"])) ==
               ["Another comment", "First line\nSecond line"]

      assert [%{"image_id" => ^target_id, "user_agent" => "Test Browser/1.0"}] =
               files["reports.jsonl"]

      assert [%{"image_id" => ^target_id}] = files["image_faves.jsonl"]
      assert [%{"image_id" => ^target_id, "up" => true}] = files["image_votes.jsonl"]
    end

    test "exports forum posts and poll choices" do
      user = confirmed_user_fixture()
      forum = forum_fixture()
      {topic, poll} = topic_with_poll_fixture(forum, user)
      option_id = hd(Repo.preload(poll, :options).options).id

      {:ok, _} =
        PollVotes.create_votes(actor(user), forum.short_name, topic.slug, %{
          "option_ids" => [to_string(option_id)]
        })

      files = export(user)

      assert [%{"body" => "Test topic body"}] = files["posts.jsonl"]
      assert [%{"poll_option_id" => ^option_id}] = files["poll_votes.jsonl"]
    end
  end

  defp export(user) do
    assert {:ok, path} = DataExports.create_export(actor(user))
    assert {:ok, entries} = :zip.extract(String.to_charlist(path), [:memory])

    Map.new(entries, fn {name, contents} ->
      assert contents == "" or String.ends_with?(contents, "\n")
      rows = contents |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)
      {to_string(name), rows}
    end)
  end
end
