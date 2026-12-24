defmodule Philomena.DataExports.WriteFailureTest do
  use Philomena.DataCase, async: false
  use Patch

  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures

  alias Philomena.DataExports

  describe "create_export/1" do
    test "reports a write failure if the ZIP writer cannot open the path" do
      user = confirmed_user_fixture()
      patch(Briefly, :create, {:ok, System.tmp_dir!()})

      assert DataExports.create_export(actor(user)) == {:error, :write_failed}
    end
  end
end
