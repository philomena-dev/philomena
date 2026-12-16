defmodule Mix.Tasks.ConvertToComponents.JSONViewRenderClauseRewritePass do
  def rewrite(ast, module, rewrites) do
    rewrite = Map.fetch!(rewrites, module)

    Macro.prewalk(ast, fn
      {:def, def_meta, [def_head | def_rest]} ->
        {:def, def_meta, [rewrite_in_head(def_head, rewrite) | def_rest]}

      node ->
        node
    end)
  end

  def rewrite_in_head(ast, rewrite) do
    Macro.prewalk(ast, fn
      {:render, meta, [{:__block__, _block_meta, [name]} | rest]} ->
        function = Map.fetch!(rewrite.render_rewrites, name)
        {function, meta, rest}

      node ->
        node
    end)
  end
end
