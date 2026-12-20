defmodule PhilomenaWeb.Api.Json.DnpJSON do
  def index(%{dnps: dnp, total: total} = assigns) do
    %{
      dnps: Enum.map(dnp, fn d -> Map.merge(assigns, %{dnp: d}) |> dnp() end),
      total: total
    }
  end

  def show(%{dnp: dnp} = assigns) do
    %{dnp: Map.merge(assigns, %{dnp: dnp}) |> dnp()}
  end

  def dnp(%{dnp: dnp}) do
    %{
      id: dnp.id,
      dnp_type: dnp.dnp_type,
      conditions: dnp.conditions,
      reason: if(!dnp.hide_reason, do: dnp.reason),
      created_at: dnp.created_at
    }
  end
end
