defmodule Mix.Tasks.ConvertToComponents.ViewAliasContractionPass do
  alias Mix.Tasks.ConvertToComponents.Config

  def rewrite(ast, %Config{} = config) do
    Macro.prewalk(ast, MapSet.new(), fn
      {:defmodule, meta, [name, [{{:__block__, _, [:do]} = key, body}]]}, _aliases ->
        {body, aliases} = rewrite_in_body(body, config)

        {{:defmodule, meta, [name, [{key, body}]]}, aliases}

      node, aliases ->
        {node, aliases}
    end)
  end

  defp rewrite_in_body(nodes, %Config{} = config) do
    web_module_fragment = config.web_module_fragment

    Macro.prewalk(nodes, MapSet.new(), fn
      {:__aliases__, alias_meta, [^web_module_fragment, leaf] = module_components}, aliases ->
        {
          {:__aliases__, alias_meta, [leaf]},
          MapSet.put(aliases, Module.concat(module_components))
        }

      node, aliases ->
        {node, aliases}
    end)
  end
end
