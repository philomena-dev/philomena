defmodule Philomena.StagedUploadsTest do
  use Philomena.DataCase, async: false

  import Philomena.AttributionFixtures, only: [actor: 1]
  import Philomena.UsersFixtures
  import Plug.Conn

  alias Philomena.{Adverts, Autocomplete, Badges, Tags, Users}

  alias Philomena.{
    AdvertsFixtures,
    AutocompleteFixtures,
    BadgesFixtures,
    ImagesFixtures,
    TagsFixtures
  }

  alias Philomena.Files.Temporary
  alias Philomena.ModerationLogs.ModerationLog
  alias PhilomenaMedia.Objects

  setup {PhilomenaMedia.ObjectsHelpers, :stub_backends}

  test "a replacement uploads once per backend, commits the key and deletes the old image" do
    tag = TagsFixtures.tag_fixture() |> change(image: "old.png") |> Repo.update!()

    assert {:ok, updated} =
             Tags.update_tag_image(
               actor(moderator_user_fixture()),
               tag.slug,
               ImagesFixtures.media_png_upload()
             )

    assert Repo.reload!(tag).image == updated.image
    root = Application.fetch_env!(:philomena, :tag_file_root)
    old_key = Path.join(root, tag.image)
    assert [%Temporary{state: "orphan", storage_key: ^old_key}] = Repo.all(Temporary)

    for bucket <- ["primary", "replica"] do
      new_path = Path.join(["/", bucket, root, updated.image])
      old_path = Path.join(["/", bucket, old_key])
      assert_received {:request, %{method: "PUT", request_path: ^new_path}}
      assert_received {:request, %{method: "DELETE", request_path: ^old_path}}
    end

    refute_received {:request, _}
  end

  test "validation errors never stage a file" do
    assert {:error, changeset} =
             Badges.create_badge(
               actor(admin_user_fixture()),
               %{},
               BadgesFixtures.media_svg_upload()
             )

    assert errors_on(changeset).title
    refute Repo.exists?(Temporary)
    refute_received {:request, _}
  end

  test "a missing replacement cannot reuse the advert's existing image" do
    advert = AdvertsFixtures.advert_fixture()

    assert {:error, changeset} =
             Adverts.update_advert_image(actor(admin_user_fixture()), advert.id, nil)

    assert errors_on(changeset).image == ["can't be blank"]
    assert Repo.reload!(advert).image == advert.image
    refute Repo.exists?(Temporary)
    refute Repo.exists?(ModerationLog)
    refute_received {:request, _}
  end

  @tag capture_log: true
  test "a failed delete leaves the removed avatar tracked for pruning" do
    user = user_with_avatar_fixture()
    owner = self()

    Req.Test.stub(Objects, fn conn ->
      send(owner, {:request, conn})
      send_resp(conn, 403, "denied")
    end)

    assert {:ok, _} = Users.delete_avatar(actor(user))
    refute Repo.reload!(user).avatar
    key = Path.join(Application.fetch_env!(:philomena, :avatar_file_root), user.avatar)
    assert [%Temporary{state: "orphan", storage_key: ^key}] = Repo.all(Temporary)

    for bucket <- ["primary", "replica"] do
      path = Path.join(["/", bucket, key])
      assert_received {:request, %{method: "DELETE", request_path: ^path}}
    end

    refute_received {:request, _}
  end

  describe "when the replica refuses the upload" do
    @describetag capture_log: true

    setup do
      owner = self()

      Req.Test.stub(Objects, fn conn ->
        send(owner, {:request, conn})

        case conn.host do
          "east.example.com" -> send_resp(conn, 200, "")
          "west.example.com" -> send_resp(conn, 403, "denied")
        end
      end)
    end

    test "an advert keeps its old image and no moderation log is written" do
      advert = AdvertsFixtures.advert_fixture()

      assert {:error, changeset} =
               Adverts.update_advert_image(
                 actor(admin_user_fixture()),
                 advert.id,
                 AdvertsFixtures.media_png_upload()
               )

      assert errors_on(changeset).image == ["could not be uploaded"]
      assert Repo.reload!(advert).image == advert.image
      refute Repo.exists?(ModerationLog)
      assert_orphan(:advert_file_root, changeset.changes.image, "image/png")
    end

    test "a badge is neither created nor logged" do
      assert {:error, changeset} =
               Badges.create_badge(
                 actor(admin_user_fixture()),
                 %{title: "Test"},
                 BadgesFixtures.media_svg_upload()
               )

      assert errors_on(changeset).image == ["could not be uploaded"]
      refute Repo.exists?(Badges.Badge)
      refute Repo.exists?(ModerationLog)
      assert_orphan(:badge_file_root, changeset.changes.image, "image/svg+xml")
    end

    test "a tag keeps its old image and no moderation log is written" do
      tag = TagsFixtures.tag_fixture() |> change(image: "old.png") |> Repo.update!()

      assert {:error, changeset} =
               Tags.update_tag_image(
                 actor(moderator_user_fixture()),
                 tag.slug,
                 ImagesFixtures.media_png_upload()
               )

      assert errors_on(changeset).image == ["could not be uploaded"]
      assert Repo.reload!(tag).image == tag.image
      refute Repo.exists?(ModerationLog)
      assert_orphan(:tag_file_root, changeset.changes.image, "image/png")
    end

    test "the avatar is unchanged" do
      user = user_with_avatar_fixture()

      assert {:error, changeset} =
               Users.update_avatar(actor(user), ImagesFixtures.media_png_upload())

      assert errors_on(changeset).avatar == ["could not be uploaded"]
      assert Repo.reload!(user).avatar == user.avatar
      assert_orphan(:avatar_file_root, changeset.changes.avatar, "image/png")
    end

    test "autocomplete keeps the previous binary even if it is due for pruning" do
      old =
        AutocompleteFixtures.autocomplete_fixture(
          "old.bin",
          DateTime.add(DateTime.utc_now(:second), -8, :day)
        )

      error =
        assert_raise MatchError, ~r/could not be uploaded/, fn ->
          Autocomplete.generate_and_prune_autocomplete!()
        end

      assert {:error, changeset} = error.term
      assert errors_on(changeset).file == ["could not be uploaded"]
      assert Autocomplete.get_autocomplete() == old
      filename = changeset.changes.file
      assert Path.extname(filename) == ".bin"
      assert_orphan(:autocomplete_file_root, filename, "application/octet-stream")
    end
  end

  defp assert_orphan(root, filename, mime) do
    key = Path.join(Application.fetch_env!(:philomena, root), filename)
    assert [%Temporary{state: "orphan", storage_key: ^key}] = Repo.all(Temporary)

    for bucket <- ["primary", "replica"] do
      path = Path.join(["/", bucket, key])
      assert_received {:request, %{method: "PUT", request_path: ^path} = conn}
      assert get_req_header(conn, "content-type") == [mime]
    end

    refute_received {:request, _}
  end
end
