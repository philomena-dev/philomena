defmodule PhilomenaWeb.Image.SubscriptionController do
  use PhilomenaWeb, :controller

  alias Philomena.Images

  action_fallback PhilomenaWeb.FallbackController

  def create(conn, params) do
    case Images.create_image_subscription(conn.assigns.actor, params["image_id"]) do
      {:ok, image} ->
        render(conn, :subscription, image: image, watching: true, layout: false)

      {:error, %Ecto.Changeset{}} ->
        render(conn, :error, layout: false)

      {:error, _} = error ->
        error
    end
  end

  def delete(conn, params) do
    with {:ok, image} <- Images.delete_image_subscription(conn.assigns.actor, params["image_id"]) do
      render(conn, :subscription, image: image, watching: false, layout: false)
    end
  end
end
