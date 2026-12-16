defmodule Mix.Tasks.ConvertToComponents.ViewMapping do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta

  @enforce_keys [:path, :module, :templates]
  defstruct [:path, :module, :templates]

  def generate(%Config{} = config) do
    all_views =
      "lib/#{config.web_name}/views/**/*_view.ex"
      |> Path.wildcard()
      |> Enum.sort()
      |> Kernel.--(config.excluded_view_files)

    view_modules = Meta.resolve_modules(all_views)

    {json_api_views, html_views} =
      Enum.split_with(all_views, &String.contains?(&1, "/api/json/"))

    json_api_views =
      Enum.map(json_api_views, fn view_path ->
        [view_module] = Map.fetch!(view_modules, view_path)
        %__MODULE__{path: view_path, module: view_module, templates: []}
      end)

    html_views_and_templates =
      Enum.map(html_views, fn view_path ->
        [view_module] = Map.fetch!(view_modules, view_path)

        %__MODULE__{
          path: view_path,
          module: view_module,
          templates: glob_templates(view_path, "heex", config.web_name)
        }
      end)

    %{
      json_api: json_api_views,
      html: html_views_and_templates
    }
  end

  defp glob_templates(view_path, template_type, web_name) do
    ["lib", ^web_name, "views" | path_components] = Path.split(view_path)

    path_components
    |> Path.join()
    |> String.replace(~r/_view\.ex\z/, "")
    |> then(&"lib/#{web_name}/templates/#{&1}/*.html.#{template_type}")
    |> Path.wildcard()
  end
end
