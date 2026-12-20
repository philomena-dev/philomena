defmodule PhilomenaWeb.Api.Json.GalleryJSON do
  def index(%{galleries: galleries, total: total}) do
    %{
      galleries: Enum.map(galleries, &gallery(%{gallery: &1})),
      total: total
    }
  end

  def show(%{gallery: gallery}) do
    %{gallery: gallery(%{gallery: gallery})}
  end

  def gallery(%{gallery: gallery}) do
    %{
      id: gallery.id,
      title: gallery.title,
      thumbnail_id: gallery.thumbnail_id,
      spoiler_warning: gallery.spoiler_warning,
      description: gallery.description,
      creator: if(!!gallery.user and !gallery.anonymous, do: gallery.user.name),
      creator_id: if(!gallery.anonymous, do: gallery.user_id)
    }
  end
end
