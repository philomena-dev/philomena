defmodule Mix.Tasks.ConvertToComponents.ViewUseHTMLRewritePass do
  def rewrite(ast) do
    Macro.prewalk(ast, fn
      {:use, use_meta, [aliases, {:__block__, block_meta, [:view]}]} ->
        {:use, use_meta, [aliases, {:__block__, block_meta, [:html]}]}

      node ->
        node
    end)
  end
end
