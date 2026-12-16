defmodule Mix.Tasks.ConvertToComponents.Rewrite do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta
  alias Mix.Tasks.ConvertToComponents.ViewMapping

  alias Mix.Tasks.ConvertToComponents.JSONViewRenderClauseExtractionPass

  @default_conflicts MapSet.new([:form, :link, :tag])
  @enforce_keys [
    :type,
    :old_view_path,
    :new_module,
    :new_module_path,
    :new_template_path,
    :embed_directive_glob,
    :embeds_templates?,
    :template_path_rewrites,
    :render_rewrites
  ]
  defstruct @enforce_keys

  def html(%ViewMapping{path: path}, %Config{} = config)
      when path == config.core_components_view_file do
    %__MODULE__{
      type: :core_components,
      old_view_path: path,
      new_module: Module.concat([config.web_module_fragment, :CoreComponents]),
      new_module_path: "lib/#{config.web_name}/components/core_components.ex",
      new_template_path: nil,
      embed_directive_glob: nil,
      embeds_templates?: false,
      template_path_rewrites: %{},
      render_rewrites: %{}
    }
  end

  def html(%ViewMapping{path: path, templates: templates}, %Config{} = config)
      when path == config.layout_view_file do
    template_path = "lib/#{config.web_name}/components/layouts"

    template_mapping =
      template_paths_to_function_components(templates, template_path, @default_conflicts)

    %__MODULE__{
      type: :layouts,
      old_view_path: path,
      new_module: Module.concat([config.web_module_fragment, :Layouts]),
      new_module_path: "lib/#{config.web_name}/components/layouts.ex",
      new_template_path: "lib/#{config.web_name}/components/layouts",
      embed_directive_glob: "layouts/*",
      embeds_templates?: true,
      template_path_rewrites: template_mapping.paths,
      render_rewrites: template_mapping.renders
    }
  end

  def html(%ViewMapping{module: module, path: path, templates: templates}, _config) do
    module_mapping = view_module_to_html(module)
    view_path_mapping = view_path_to_html(path)

    template_mapping =
      template_paths_to_function_components(
        templates,
        view_path_mapping.template_path,
        @default_conflicts
      )

    %__MODULE__{
      type: :html,
      old_view_path: path,
      new_module: module_mapping,
      new_module_path: view_path_mapping.base_path,
      new_template_path: view_path_mapping.template_path,
      embed_directive_glob: view_path_mapping.embed_directive,
      embeds_templates?: template_mapping.embeds_templates?,
      template_path_rewrites: template_mapping.paths,
      render_rewrites: template_mapping.renders
    }
  end

  def json(%ViewMapping{module: module, path: path}) do
    module_mapping = view_module_to_json(module)
    view_path_mapping = view_path_to_json(path)

    %__MODULE__{
      type: :json,
      old_view_path: path,
      new_module: module_mapping,
      new_module_path: view_path_mapping,
      new_template_path: nil,
      embed_directive_glob: nil,
      embeds_templates?: false,
      template_path_rewrites: nil,
      render_rewrites: json_render_clauses_to_functions(path)
    }
  end

  defp view_module_to_html(module) do
    module
    |> Atom.to_string()
    |> String.replace(~r/View\z/, "HTML")
    |> String.to_atom()
  end

  defp view_path_to_html(path) do
    base_path =
      path
      |> String.replace(~r/_view\.ex\z/, "_html.ex")
      |> String.replace(~r{/views/}, "/html/")

    template_path = String.replace(base_path, ~r/_html\.ex\z/, "")
    embed_directive = "#{Path.basename(template_path)}/*"

    %{
      base_path: base_path,
      template_path: template_path,
      embed_directive: embed_directive
    }
  end

  defp template_paths_to_function_components(template_paths, template_base, conflicts) do
    {paths, renders, _conflicts} =
      Enum.reduce(template_paths, {%{}, %{}, conflicts}, fn template_path,
                                                            {paths, renders, conflicts} ->
        component_info = component_info(template_path, conflicts)
        candidate_path = {:file, Path.join([template_base, component_info.template_name])}

        # candidate_path =
        #   if component_info.inline? do
        #     {:inline, component_info.component_name}
        #   else
        #     {:file, Path.join([template_base, component_info.template_name])}
        #   end

        if MapSet.member?(conflicts, component_info.component_name) do
          raise "Template #{template_path}: conflicts with existing function defined" <>
                  " in the same view module"
        end

        {
          Map.put(paths, template_path, candidate_path),
          Map.put(renders, component_info.render_invocation, component_info.component_name),
          MapSet.put(conflicts, component_info.component_name)
        }
      end)

    embeds_templates? = Enum.any?(paths, &match?({_, {:file, _}}, &1))

    %{
      paths: paths,
      renders: renders,
      embeds_templates?: embeds_templates?
    }
  end

  defp component_info(template_path, conflicts) do
    template_name = Path.basename(template_path)
    render_invocation = String.replace(template_name, ~r/\.h?eex\z/, "")
    component_name = String.replace(template_name, ~r/\.html\.h?eex\z/, "")

    component_name =
      with "_" <> partial_name <- component_name,
           partial_name <- String.to_atom(partial_name),
           false <- MapSet.member?(conflicts, partial_name) do
        partial_name
      else
        _ -> String.to_atom(component_name)
      end

    # template_line_count = File.read!(template_path) |> String.count("\n")
    # inline? = String.starts_with?(component_name, "_") or template_line_count <= 20

    %{
      template_name: "#{component_name}.html.heex",
      render_invocation: render_invocation,
      component_name: component_name,
      inline?: false
    }
  end

  defp view_module_to_json(module) do
    module
    |> Atom.to_string()
    |> String.replace(~r/View\z/, "JSON")
    |> String.to_atom()
  end

  defp view_path_to_json(path) do
    path
    |> String.replace(~r/_view\.ex\z/, "_json.ex")
    |> String.replace(~r{/views/}, "/json/")
  end

  defp json_render_clauses_to_functions(filename) do
    source = File.read!(filename)
    {ast, _comments} = Meta.string_to_quoted_with_comments!(source)
    {_ast, clause_mapping} = JSONViewRenderClauseExtractionPass.rewrite(ast)
    clause_mapping
  end
end
