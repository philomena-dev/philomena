defmodule Mix.Tasks.ConvertToComponents.ViewAliasRewritePass do
  def rewrite(ast, rewrites) do
    Macro.prewalk(ast, fn
      {:__aliases__, _meta, referenced_module} = node ->
        candidate_module = Module.concat(referenced_module)

        if Map.has_key?(rewrites, candidate_module) do
          rewrite = Map.fetch!(rewrites, candidate_module)
          {:__aliases__, [], Enum.map(Module.split(rewrite.new_module), &String.to_atom/1)}
        else
          node
        end

      node ->
        node
    end)
  end
end
