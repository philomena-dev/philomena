defmodule Philomena.AutocompleteTest do
  use Philomena.DataCase, async: true

  import Philomena.AutocompleteFixtures

  alias Philomena.Autocomplete
  alias Philomena.Autocomplete.Autocomplete, as: Artifact
  alias Philomena.Files.Temporary
  alias Philomena.Repo

  describe "get_autocomplete/0" do
    test "returns nil before an artifact has been generated" do
      assert is_nil(Autocomplete.get_autocomplete())
    end

    test "returns the most recently created artifact regardless of insertion order" do
      latest = autocomplete_fixture("latest.bin")
      autocomplete_fixture("older.bin", DateTime.add(latest.created_at, -1, :day))

      assert Autocomplete.get_autocomplete() == latest
    end
  end

  describe "generate_and_prune_autocomplete!/0" do
    test "records a .bin storage key for the generated artifact" do
      assert :ok = Autocomplete.generate_and_prune_autocomplete!()

      assert %Artifact{file: file} = Autocomplete.get_autocomplete()
      assert Path.type(file) == :relative
      assert Path.extname(file) == ".bin"
      refute Repo.exists?(Temporary)
    end

    test "prunes artifacts older than a week and keeps recent ones" do
      now = DateTime.utc_now(:second)
      stale = autocomplete_fixture("stale.bin", DateTime.add(now, -8, :day))
      recent = autocomplete_fixture("recent.bin", DateTime.add(now, -6, :day))

      assert :ok = Autocomplete.generate_and_prune_autocomplete!()

      assert is_nil(Repo.reload(stale))
      assert Repo.reload(recent) == recent
      assert Repo.aggregate(Artifact, :count) == 2
      refute Autocomplete.get_autocomplete().file == recent.file
      old_key = Path.join(Application.fetch_env!(:philomena, :autocomplete_file_root), stale.file)
      assert [%Temporary{state: "orphan", storage_key: ^old_key}] = Repo.all(Temporary)
    end
  end
end
