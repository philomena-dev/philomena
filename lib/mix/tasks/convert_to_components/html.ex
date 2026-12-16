defmodule Mix.Tasks.ConvertToComponents.HTML do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta
  alias Mix.Tasks.ConvertToComponents.Rewrite

  # View passes
  alias Mix.Tasks.ConvertToComponents.ViewAliasContractionPass
  alias Mix.Tasks.ConvertToComponents.ViewAliasExpansionPass
  alias Mix.Tasks.ConvertToComponents.ViewAliasInjectionPass
  alias Mix.Tasks.ConvertToComponents.ViewAliasRewritePass
  alias Mix.Tasks.ConvertToComponents.ViewComponentInjectionPass
  alias Mix.Tasks.ConvertToComponents.ViewComponentizationPass
  alias Mix.Tasks.ConvertToComponents.ViewUseHTMLRewritePass

  # Template passes
  alias Mix.Tasks.ConvertToComponents.TemplateAliasContractionPass
  alias Mix.Tasks.ConvertToComponents.TemplateAliasRewritePass
  alias Mix.Tasks.ConvertToComponents.TemplateComponentizationPass
  alias Mix.Tasks.ConvertToComponents.TemplateWhitespaceContractionPass

  def transform(module, %Rewrite{} = rewrite, %Config{} = config, rewrites) do
    {file_templates, inline_templates, template_aliases} =
      Enum.reduce(
        rewrite.template_path_rewrites,
        {%{}, %{}, MapSet.new()},
        fn {filename, {type, target}}, {file_templates, inline_templates, aliases} ->
          {rewritten, new_aliases} =
            template(filename, Path.extname(filename), config, rewrites, module)

          aliases = MapSet.union(aliases, new_aliases)

          if type == :inline do
            {
              file_templates,
              Map.put(inline_templates, target, rewritten),
              aliases
            }
          else
            {
              Map.put(file_templates, target, rewritten),
              inline_templates,
              aliases
            }
          end
        end
      )

    source =
      view(
        rewrite.old_view_path,
        config,
        rewrites,
        module,
        inline_templates,
        template_aliases
      )

    %{
      delete: [rewrite.old_view_path | Enum.map(rewrite.template_path_rewrites, &elem(&1, 0))],
      insert: [{rewrite.new_module_path, source} | Enum.to_list(file_templates)]
    }
  end

  defp template(filename, ".heex", %Config{} = config, rewrites, module) do
    source = File.read!(filename)

    {rewritten, aliases} =
      source
      |> Meta.parse_heex!(config)
      |> TemplateWhitespaceContractionPass.rewrite()
      |> TemplateComponentizationPass.rewrite(config, rewrites, module)
      |> TemplateAliasRewritePass.rewrite(config, rewrites)
      |> TemplateAliasContractionPass.rewrite(config)

    {
      Meta.heex_to_string(rewritten, config, source),
      aliases
    }
  end

  defp view(
         filename,
         %Config{} = config,
         rewrites,
         module,
         templates,
         template_aliases
       ) do
    source = File.read!(filename)

    {ast, comments} = Meta.string_to_quoted_with_comments!(source)

    {ast, aliases} =
      ast
      |> ViewAliasExpansionPass.rewrite(rewrites)
      |> ViewComponentizationPass.rewrite(rewrites, module)
      |> ViewAliasRewritePass.rewrite(rewrites)
      |> ViewUseHTMLRewritePass.rewrite()
      |> ViewAliasContractionPass.rewrite(config)

    aliases = MapSet.union(aliases, template_aliases)

    ast
    |> ViewComponentInjectionPass.rewrite(rewrites, module, templates)
    |> ViewAliasInjectionPass.rewrite(aliases)
    |> Meta.quoted_to_string(config, comments: comments)
    |> IO.iodata_to_binary()
  end
end
