defmodule PhilomenaWeb.Notification.CategoryHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.NotificationHTML
  alias PhilomenaWeb.PaginationHTML
  defdelegate name_of_category(category), to: NotificationHTML

  embed_templates "category/*"
end
