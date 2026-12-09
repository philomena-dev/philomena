defmodule Philomena.Workers.ThumbnailVisibilityJob do
  use Oban.Worker, queue: :images, max_attempts: 5

  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Images.Thumbnailer
  alias Philomena.Multi
  alias Philomena.Repo

  @spec put_enqueue(
          Multi.t(),
          :hide | :unhide | :destroy,
          (Multi.changes() -> {integer(), String.t()})
        ) :: Multi.t()
  def put_enqueue(%Multi{} = multi, action, image_and_key) do
    Philomena.JobQueue.put_enqueue(multi, __MODULE__, fn changes ->
      {image_id, key} = image_and_key.(changes)
      %{action: action, image_id: image_id, key: key}
    end)
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"action" => action, "image_id" => image_id, "key" => key}}) do
    image = Repo.get!(Image, image_id)

    case action do
      "hide" -> Thumbnailer.hide_thumbnails(image, key)
      "unhide" -> Thumbnailer.unhide_thumbnails(image, key)
      "destroy" -> Thumbnailer.destroy_thumbnails(image, key)
    end

    files =
      Thumbnailer.thumbnail_urls(image, key) ++
        Thumbnailer.thumbnail_urls(image, nil)

    Images.perform_purge(files)
  end
end
