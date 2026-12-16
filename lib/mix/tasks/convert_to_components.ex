defmodule Mix.Tasks.ConvertToComponents do
  use Mix.Task

  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Rewrite

  alias Mix.Tasks.ConvertToComponents.ControllerMapping
  alias Mix.Tasks.ConvertToComponents.ViewMapping

  alias Mix.Tasks.ConvertToComponents.Controller
  alias Mix.Tasks.ConvertToComponents.HTML
  alias Mix.Tasks.ConvertToComponents.JSON

  @impl true
  def run(_args) do
    config = Config.new()
    controller_mapping = ControllerMapping.generate(config)
    view_mapping = ViewMapping.generate(config)

    html_rewrites =
      Enum.map(view_mapping.html, fn %{module: module} = mapping ->
        {module, Rewrite.html(mapping, config)}
      end)

    json_rewrites =
      Enum.map(view_mapping.json_api, fn %{module: module} = mapping ->
        {module, Rewrite.json(mapping)}
      end)

    rewrites = Map.new(html_rewrites ++ json_rewrites)

    Enum.each(json_rewrites, fn {module, rewrite} ->
      module
      |> JSON.transform(rewrite, config, rewrites)
      |> apply()
    end)

    Enum.each(html_rewrites, fn {module, rewrite} ->
      module
      |> HTML.transform(rewrite, config, rewrites)
      |> apply()
    end)

    Enum.each(controller_mapping, fn {module, path} ->
      module
      |> Controller.transform(config, path, rewrites)
      |> apply()
    end)
  end

  defp apply(%{delete: deletions, insert: insertions}) do
    Enum.each(deletions, &File.rm/1)

    Enum.each(insertions, fn {filename, contents} ->
      dir = Path.dirname(filename)
      File.mkdir_p!(dir)
      File.write!(filename, contents <> "\n")
    end)
  end
end
