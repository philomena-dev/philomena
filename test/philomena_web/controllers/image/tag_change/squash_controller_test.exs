defmodule PhilomenaWeb.Image.TagChange.SquashControllerTest do
  use PhilomenaWeb.ConnCase, async: true

  import Philomena.ImagesFixtures

  for role <- [:user, :banned_user, :banned_admin] do
    describe "#{role}" do
      setup :"register_and_log_in_#{role}"

      test "squash authorization", %{conn: conn} do
        image = image_fixture()
        conn = post(conn, ~p"/images/#{image}/tag_changes/squash")

        assert redirected_to(conn) == "/"
      end
    end
  end

  test "anonymous cannot squash", %{conn: conn} do
    assert conn |> post(~p"/images/1/tag_changes/squash") |> redirected_to() == "/"
  end

  describe "invalid target" do
    setup :register_and_log_in_moderator

    test "malformed image id", %{conn: conn} do
      assert conn |> post(~p"/images/invalid/tag_changes/squash") |> redirected_to() == "/"
    end
  end
end

defmodule PhilomenaWeb.Image.TagChange.SquashController.SearchTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Philomena.ImagesFixtures

  for role <- [:moderator, :admin] do
    describe "#{role}" do
      setup :"register_and_log_in_#{role}"

      test "squash authorization", %{conn: conn} do
        image = image_fixture()
        conn = post(conn, ~p"/images/#{image}/tag_changes/squash")

        assert redirected_to(conn) == ~p"/images/#{image}/tag_changes"
      end
    end
  end
end
