defmodule Philomena.WorkerTest do
  use Philomena.DataCase, async: false
  use Patch

  @moduletag :search

  import Philomena.ImagesFixtures

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Images.Thumbnailer
  alias Philomena.Workers.IndexJob
  alias Philomena.Workers.ThumbnailJob
  alias Philomena.Workers.ThumbnailVisibilityJob
  alias Philomena.Workers.UserRenameJob
  alias PhilomenaQuery.Search

  @index_contexts [
    {"Comments", Philomena.Comments},
    {"Filters", Philomena.Filters},
    {"Galleries", Philomena.Galleries},
    {"Images", Philomena.Images},
    {"Posts", Philomena.Posts},
    {"Reports", Philomena.Reports},
    {"TagChanges", Philomena.TagChanges},
    {"Tags", Philomena.Tags},
    {"Users", Philomena.Users}
  ]

  @rename_contexts [
    Philomena.Images,
    Philomena.Comments,
    Philomena.Posts,
    Philomena.Galleries,
    Philomena.Reports,
    Philomena.Filters,
    Philomena.TagChanges,
    Philomena.Users
  ]

  setup do
    Search.clear_index!(Image)
    :ok
  end

  defp assert_exact_call(module, function, arguments) do
    call = {function, arguments}
    assert Enum.count(history(module), &(&1 == call)) == 1
  end

  test "the index worker indexes matching records" do
    image = image_fixture()

    assert :ok =
             IndexJob.perform(%Oban.Job{
               args: %{"module" => "Images", "column" => "id", "condition" => [image.id]}
             })

    :ok = Search.refresh_index!(Image)

    hits = Search.search(Image, %{query: %{match_all: %{}}})["hits"]["hits"]
    assert Enum.any?(hits, &(&1["_id"] == to_string(image.id)))
  end

  test "the index worker routes every job name to its context" do
    Enum.each(@index_contexts, fn {_name, context} ->
      patch(context, :perform_reindex, :ok)
    end)

    Enum.each(@index_contexts, fn {name, _context} ->
      assert :ok =
               IndexJob.perform(%Oban.Job{
                 args: %{"module" => name, "column" => "id", "condition" => [123]}
               })
    end)

    Enum.each(@index_contexts, fn {_name, context} ->
      assert_exact_call(context, :perform_reindex, [:id, [123]])
    end)
  end

  test "the thumbnail worker generates media and broadcasts completion" do
    image = image_fixture() |> Repo.reload!()
    patch(Thumbnailer, :generate_thumbnails, :ok)
    patch(Images, :perform_purge, :ok)
    :ok = Events.subscribe_events()

    assert :ok ==
             ThumbnailJob.perform(%Oban.Job{args: %{"image_id" => image.id, "purge?" => false}})

    assert_exact_call(Thumbnailer, :generate_thumbnails, [image])
    assert history(Images) == []
    assert_receive %Events.ImageProcess{image_id: image_id}
    assert image_id == image.id
  end

  test "the thumbnail worker does not broadcast completion for unapproved images" do
    image = image_fixture(approved: false) |> Repo.reload!()
    patch(Thumbnailer, :generate_thumbnails, :ok)
    patch(Images, :perform_purge, :ok)
    :ok = Events.subscribe_events()

    assert :ok ==
             ThumbnailJob.perform(%Oban.Job{args: %{"image_id" => image.id, "purge?" => false}})

    assert_exact_call(Thumbnailer, :generate_thumbnails, [image])
    assert history(Images) == []
    refute_receive %Events.ImageProcess{image_id: _}
  end

  test "the thumbnail worker purges visible and hidden paths after generating thumbnails" do
    patch(Thumbnailer, :generate_thumbnails, :ok)
    patch(Images, :perform_purge, :ok)

    for key <- [nil, "hidden-key"] do
      image = image_fixture(hidden_image_key: key) |> Repo.reload!()
      visible = Thumbnailer.thumbnail_urls(image, nil)
      expected = if key, do: Thumbnailer.thumbnail_urls(image, key) ++ visible, else: visible

      assert :ok =
               ThumbnailJob.perform(%Oban.Job{args: %{"image_id" => image.id, "purge?" => true}})

      assert_exact_call(Thumbnailer, :generate_thumbnails, [image])
      assert_exact_call(Images, :perform_purge, [expected])
    end
  end

  test "the thumbnail visibility worker moves thumbnails in the requested direction" do
    image = image_fixture() |> Repo.reload!()
    image_query = where(Image, id: ^image.id)
    patch(Thumbnailer, :hide_thumbnails, :ok)
    patch(Thumbnailer, :unhide_thumbnails, :ok)
    patch(Thumbnailer, :destroy_thumbnails, :ok)
    patch(Images, :perform_purge, :ok)

    for {action, call, state} <- [
          {"hide", :hide_thumbnails, true},
          {"unhide", :unhide_thumbnails, false},
          {"destroy", :destroy_thumbnails, true}
        ] do
      Repo.update_all(image_query,
        set: [hidden_from_users: state, hidden_image_key: "hidden-key"]
      )

      image = Repo.reload!(image)

      assert :ok =
               ThumbnailVisibilityJob.perform(%Oban.Job{
                 args: %{"action" => action, "image_id" => image.id, "key" => "hidden-key"}
               })

      assert_exact_call(Thumbnailer, call, [image, "hidden-key"])
    end

    files =
      Thumbnailer.thumbnail_urls(image, "hidden-key") ++ Thumbnailer.thumbnail_urls(image, nil)

    assert Enum.count(history(Images), &(&1 == {:perform_purge, [files]})) == 3
  end

  test "the rename worker updates every index containing a user name" do
    Enum.each(@rename_contexts, &patch(&1, :user_name_reindex, :ok))

    assert :ok =
             UserRenameJob.perform(%Oban.Job{
               args: %{"old_name" => "Old Name", "new_name" => "New Name"}
             })

    Enum.each(@rename_contexts, fn context ->
      assert_exact_call(context, :user_name_reindex, ["Old Name", "New Name"])
    end)
  end
end
