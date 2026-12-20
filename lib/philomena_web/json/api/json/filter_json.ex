defmodule PhilomenaWeb.Api.Json.FilterJSON do
  def index(%{filters: filters, total: total} = assigns) do
    %{
      filters: Enum.map(filters, fn f -> Map.merge(assigns, %{filter: f}) |> filter() end),
      total: total
    }
  end

  def show(%{filter: filter} = assigns) do
    %{filter: Map.merge(assigns, %{filter: filter}) |> filter()}
  end

  def filter(%{filter: filter}) do
    %{
      id: filter.id,
      name: filter.name,
      description: filter.description,
      public: filter.public,
      system: filter.system,
      user_count: filter.user_count,
      user_id: filter.user_id,
      hidden_tag_ids: filter.hidden_tag_ids,
      spoilered_tag_ids: filter.spoilered_tag_ids,
      hidden_complex: filter.hidden_complex_str,
      spoilered_complex: filter.spoilered_complex_str
    }
  end
end
