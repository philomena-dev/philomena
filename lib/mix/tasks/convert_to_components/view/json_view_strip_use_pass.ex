defmodule Mix.Tasks.ConvertToComponents.JSONViewStripUsePass do
  def rewrite(ast) do
    Macro.prewalk(ast, fn
      {:__block__, meta, exprs} ->
        {
          :__block__,
          meta,
          Enum.reject(
            exprs,
            &match?({:use, _use_meta, [_aliases, {:__block__, _block_meta, [:view]}]}, &1)
          )
        }

      node ->
        node
    end)
  end
end
