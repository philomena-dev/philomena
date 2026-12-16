defmodule Mix.Tasks.ConvertToComponents.JSONViewRenderClauseExtractionPass do
  def rewrite(ast) do
    Macro.prewalk(ast, %{}, fn
      {:def, def_meta, [def_head | def_rest]}, acc ->
        {def_head, acc} = rewrite_in_head(def_head, acc)
        {{:def, def_meta, [def_head | def_rest]}, acc}

      node, acc ->
        {node, acc}
    end)
  end

  def rewrite_in_head(ast, acc) do
    Macro.prewalk(ast, acc, fn
      {:render, _meta, [{:__block__, _block_meta, [name]} | _rest]} = node, acc ->
        if String.ends_with?(name, ".json") do
          function =
            name
            |> String.replace(~r/\.json\z/, "")
            |> String.to_atom()

          {node, Map.put(acc, name, function)}
        else
          {node, acc}
        end

      node, acc ->
        {node, acc}
    end)
  end
end
