defmodule Mix.Tasks.ConvertToComponents.ControllerViewAliasRewritePass do
  def rewrite(ast, rewrites) do
    Macro.prewalk(ast, fn
      {:__aliases__, _meta, referenced_module} = node ->
        candidate_module = Module.concat(referenced_module)

        if Map.has_key?(rewrites, candidate_module) do
          rewrite = Map.fetch!(rewrites, candidate_module)
          quote(do: unquote(rewrite.new_module))
        else
          node
        end

      node ->
        node
    end)
  end
end
