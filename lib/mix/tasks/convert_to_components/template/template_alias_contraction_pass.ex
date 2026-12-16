defmodule Mix.Tasks.ConvertToComponents.TemplateAliasContractionPass do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta

  def rewrite(nodes, %Config{} = config) do
    config = %{config | ex_line_length: config.heex_line_length}
    web_module_fragment = config.web_module_fragment

    Meta.heex_prewalk(nodes, MapSet.new(), fn
      {:self_close, :remote_component, tag_name, attributes, tag_meta}, aliases ->
        {function, module_parts} =
          tag_name
          |> String.split(".")
          |> List.pop_at(-1)

        module = Enum.join(module_parts, ".")
        ast = Code.string_to_quoted!(module)
        {ast, aliases} = rewrite_quoted(ast, aliases, web_module_fragment)
        tag_name = "#{Macro.to_string(ast)}.#{function}"

        {
          {:self_close, :remote_component, tag_name, attributes,
           %{tag_meta | tag_name: tag_name}},
          aliases
        }

      {:eex, code, meta}, aliases ->
        {ast, comments} = Meta.string_to_quoted_with_comments!(code)
        {ast, aliases} = Macro.prewalk(ast, aliases, &rewrite_quoted(&1, &2, web_module_fragment))
        code = Meta.quoted_to_string(ast, config, comments: comments)

        {{:eex, code, meta}, aliases}

      node, aliases ->
        {node, aliases}
    end)
  end

  defp rewrite_quoted(node, aliases, web_module_fragment) do
    case node do
      {:__aliases__, alias_meta, [^web_module_fragment, leaf] = module_components} ->
        aliases = MapSet.put(aliases, Module.concat(module_components))
        {{:__aliases__, alias_meta, [leaf]}, aliases}

      _ ->
        {node, aliases}
    end
  end
end
