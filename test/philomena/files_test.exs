defmodule Philomena.FilesTest do
  use Philomena.DataCase, async: false

  import ExUnit.CaptureLog
  import Philomena.FilesFixtures
  import Philomena.ImagesFixtures, only: [media_png_upload: 0]
  import Plug.Conn

  alias Philomena.Files
  alias Philomena.Files.Temporary
  alias Philomena.Multi
  alias Philomena.Tags.Tag
  alias PhilomenaMedia.Objects

  setup {PhilomenaMedia.ObjectsHelpers, :stub_backends}

  test "staging uploads to the final key and returns the original changeset" do
    upload = media_png_upload()
    changeset = change(%Tag{}, image: "image.png", image_mime_type: "image/png")

    assert {:ok, ^changeset,
            %Temporary{state: "orphan", storage_key: "tags/image.png"} = temporary} =
             Files.stage_upload(changeset, upload, "tags", :image, :image_mime_type)

    assert Repo.reload!(temporary) == temporary

    for path <- ["/primary/tags/image.png", "/replica/tags/image.png"] do
      assert_received {:request, %{method: "PUT", request_path: ^path} = conn}
      assert get_req_header(conn, "content-type") == ["image/png"]
      assert Req.Test.raw_body(conn) == File.read!(upload.path)
    end

    refute_received {:request, _}
  end

  test "staging cannot overwrite an already tracked key" do
    temporary = temporary_fixture("tags/image.png")
    changeset = change(%Tag{}, image: "image.png", image_mime_type: "image/png")

    assert {:error, rejected} =
             Files.stage_upload(changeset, media_png_upload(), "tags", :image, :image_mime_type)

    assert errors_on(rejected).image == ["could not be uploaded"]
    refute_received {:request, _}
    assert Repo.all(Temporary) == [temporary]
  end

  test "rolling back removal leaves the old file untracked and untouched" do
    assert {:error, :later, :failed, _} =
             Multi.new()
             |> Multi.put(:tag, %Tag{image: "old.png"})
             |> Files.put_remove_file(:tag, "tags", :image)
             |> Multi.run(:later, fn _, _ -> {:error, :failed} end)
             |> Multi.transact()

    refute Repo.exists?(Temporary)
    refute_received {:request, _}
  end

  test "removal skips a missing file" do
    assert {:ok, _} =
             Multi.new()
             |> Multi.put(:tag, %Tag{})
             |> Files.put_remove_file(:tag, "tags", :image)
             |> Multi.transact()

    refute Repo.exists?(Temporary)
    refute_received {:request, _}
  end

  test "committing removes only the tracking row and rollback leaves the file for pruning" do
    temporary = temporary_fixture()
    id = temporary.id

    assert {:error, :later, :failed, %{commit: %Temporary{id: ^id}}} =
             Multi.new()
             |> Files.put_commit_temporary(temporary)
             |> Multi.run(:later, fn _, _ -> {:error, :failed} end)
             |> Multi.transact()

    assert Repo.reload!(temporary) == temporary

    assert {:ok, %{commit: %Temporary{id: ^id}}} =
             Multi.new() |> Files.put_commit_temporary(temporary) |> Multi.transact()

    refute Repo.reload(temporary)
    refute_received {:request, %{method: "DELETE"}}
    refute_received {:request, %{method: "POST"}}
  end

  test "pruning deletes only old orphans and leaves attached files for later consumption" do
    old = old_temporary("old.png")
    attached = old_temporary("attached.png")
    recent = temporary_fixture("recent.png")

    assert {:ok, %{attach: %Temporary{state: "attached"} = attached}} =
             Multi.new() |> Files.put_attach_temporary(attached) |> Multi.transact()

    assert :ok = Files.prune_temporaries!()
    refute Repo.reload(old)
    assert Repo.reload!(recent) == recent
    assert Repo.reload!(attached) == attached

    for path <- ["/primary/", "/replica/"] do
      assert_received {:request, %{method: "POST", request_path: ^path} = conn}
      body = Req.Test.raw_body(conn)
      assert body =~ "<Key>old.png</Key>"
      refute body =~ "attached.png"
      refute body =~ "recent.png"
    end

    assert :ok = Files.prune_temporaries!()
    refute_received {:request, %{method: "POST"}}
    assert {:ok, _} = Multi.new() |> Files.put_commit_temporary(attached) |> Multi.transact()
  end

  test "a partial deletion can be retried but the file can no longer be claimed" do
    temporary = old_temporary("partial.png")

    Req.Test.stub(Objects, fn
      %{host: "west.example.com"} = conn -> send_resp(conn, 403, "denied")
      conn -> send_resp(conn, 200, "")
    end)

    capture_log(fn ->
      assert_raise MatchError, ~r/no match of right hand side value:\s+:error/, fn ->
        Files.prune_temporaries!()
      end
    end)

    assert Repo.reload!(temporary).state == "pruning"

    assert {:error, {:lock_temporary, :commit}, :not_found, _} =
             Multi.new() |> Files.put_commit_temporary(temporary) |> Multi.transact()

    Req.Test.stub(Objects, &send_resp(&1, 200, ""))
    assert :ok = Files.prune_temporaries!()
    refute Repo.reload(temporary)
  end

  test "an upload cannot be attached while storage deletion is in flight" do
    temporary = old_temporary("pending.png")
    owner = self()

    Req.Test.stub(Objects, fn conn ->
      if conn.host == "east.example.com" do
        send(owner, {:deleting, self()})
        assert_receive :continue, 5000
      end

      send_resp(conn, 200, "")
    end)

    task = Task.async(&Files.prune_temporaries!/0)
    assert_receive {:deleting, backend}, 5000

    assert {:error, {:lock_temporary, :attach}, :not_found, _} =
             Multi.new() |> Files.put_attach_temporary(temporary) |> Multi.transact()

    send(backend, :continue)
    assert :ok = Task.await(task)
    refute Repo.reload(temporary)
  end

  defp old_temporary(key) do
    temporary_fixture(key)
    |> change(created_at: NaiveDateTime.add(NaiveDateTime.utc_now(:second), -2, :hour))
    |> Repo.update!()
  end
end
