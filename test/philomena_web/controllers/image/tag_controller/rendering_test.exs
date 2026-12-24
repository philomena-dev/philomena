defmodule PhilomenaWeb.Image.TagController.RenderingTest do
  use PhilomenaWeb.ConnCase, async: false

  @moduletag :search

  import Ecto.Query
  import Philomena.ImagesFixtures
  import Philomena.TagsFixtures

  alias PhilomenaQuery.Search
  alias Philomena.TagChanges.TagChange
  alias Philomena.Tags.Tag
  alias Philomena.Repo

  # Rendering the tags partial can populate the shared quick tag table.
  setup do
    Search.clear_index!(Tag)
    :ok
  end

  defp tag_names(image) do
    image |> Repo.preload(:tags, force: true) |> Map.fetch!(:tags) |> Enum.map(& &1.name)
  end

  test "PATCH as a logged-in user updates the tags and renders the partial", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    image = image_fixture()

    conn =
      patch(conn, ~p"/images/#{image}/tags", %{
        "image" => %{
          "old_tag_input" => "safe",
          "tag_input" => "safe, added test tag, other added tag"
        }
      })

    response = html_response(conn, 200)

    assert response =~ "added test tag"
    refute response =~ "Derpibooru"

    assert Enum.sort(tag_names(image)) == ["added test tag", "other added tag", "safe"]

    assert Repo.exists?(
             from tc in TagChange,
               where: tc.image_id == ^image.id and tc.user_id == ^user.id
           )
  end

  test "PATCH can remove an implied tag listed in old_tag_input", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    implied_tag = tag_fixture(name: "implied tag")
    source_tag = tag_fixture(name: "source tag")

    source_tag =
      source_tag
      |> Repo.preload(:implied_tags)
      |> Ecto.Changeset.change()
      |> Ecto.Changeset.put_assoc(:implied_tags, [implied_tag])
      |> Repo.update!()

    image = image_fixture(tags: "safe, #{source_tag.name}, #{implied_tag.name}")

    conn =
      patch(conn, ~p"/images/#{image}/tags", %{
        "image" => %{
          "old_tag_input" => "safe, #{source_tag.name}, #{implied_tag.name}",
          "tag_input" => "safe, #{source_tag.name}, replacement tag"
        }
      })

    assert html_response(conn, 200)
    assert Enum.sort(tag_names(image)) == ["replacement tag", "safe", source_tag.name]
  end

  test "PATCH adds the oc tag for an oc-namespaced tag", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    oc_tag = tag_fixture(name: "oc")
    image = image_fixture()

    conn =
      patch(conn, ~p"/images/#{image}/tags", %{
        "image" => %{
          "old_tag_input" => "safe",
          "tag_input" => "safe, #{oc_tag.name}:test character"
        }
      })

    assert html_response(conn, 200)
    assert Enum.sort(tag_names(image)) == ["oc", "oc:test character", "safe"]
  end

  test "PUT behaves like PATCH", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    image = image_fixture()

    conn =
      put(conn, ~p"/images/#{image}/tags", %{
        "image" => %{
          "old_tag_input" => "safe",
          "tag_input" => "safe, added test tag, other added tag"
        }
      })

    assert html_response(conn, 200) =~ "added test tag"
  end

  test "PATCH anonymously updates the tags", %{conn: conn} do
    image = image_fixture()

    conn =
      conn
      |> put_unique_ip()
      |> patch(~p"/images/#{image}/tags", %{
        "image" => %{
          "old_tag_input" => "safe",
          "tag_input" => "safe, added test tag, other added tag"
        }
      })

    assert html_response(conn, 200) =~ "added test tag"

    assert Repo.exists?(
             from tc in TagChange,
               where: tc.image_id == ^image.id and is_nil(tc.user_id)
           )
  end

  test "PATCH without any tag change renders the partial", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    image = image_fixture()

    conn =
      patch(conn, ~p"/images/#{image}/tags", %{
        "image" => %{"old_tag_input" => "safe", "tag_input" => "safe"}
      })

    assert html_response(conn, 200) =~ "safe"
    assert tag_names(image) == ["safe"]
    refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
  end

  test "PATCH reducing the image below 3 tags renders the partial without changing tags",
       %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    image = image_fixture()

    conn =
      patch(conn, ~p"/images/#{image}/tags", %{
        "image" => %{"old_tag_input" => "safe", "tag_input" => "safe, one more"}
      })

    assert html_response(conn, 200)
    assert tag_names(image) == ["safe"]
    refute Repo.exists?(from tc in TagChange, where: tc.image_id == ^image.id)
  end
end
