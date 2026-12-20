defmodule Philomena.Workers.ThumbnailJob do
  use Oban.Worker, queue: :images, max_attempts: 5

  alias Philomena.Events
  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Images.Thumbnailer
  alias Philomena.Multi
  alias Philomena.Repo

  @spec put_enqueue(Multi.t(), integer(), String.t(), boolean()) :: Multi.t()
  def put_enqueue(%Multi{} = multi, image_id, image_mime_type, purge?) do
    Philomena.JobQueue.put_enqueue(multi, __MODULE__, %{image_id: image_id, purge?: purge?},
      queue: queue(image_mime_type)
    )
  end

  defp queue("video/webm"), do: :videos
  defp queue(_mime_type), do: :images

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"image_id" => image_id, "purge?" => purge?}}) do
    image = Repo.get!(Image, image_id)

    Thumbnailer.generate_thumbnails(image)

    if purge? do
      files =
        if is_nil(image.hidden_image_key) do
          Thumbnailer.thumbnail_urls(image, nil)
        else
          Thumbnailer.thumbnail_urls(image, image.hidden_image_key) ++
            Thumbnailer.thumbnail_urls(image, nil)
        end

      Images.perform_purge(files)
    end

    if image.approved do
      Events.broadcast(%Events.ImageProcess{image_id: image_id})
    end

    :ok
  end
end
