defmodule Mix.Tasks.ConvertToComponents.AliasInjector do
  def insert_after_uses(ast, alias_expressions) do
    Macro.prewalk(ast, fn
      {:defmodule, meta, [name, [{{:__block__, _, [:do]} = key, body}]]} ->
        {:defmodule, meta, [name, [{key, insert_into_body(body, alias_expressions)}]]}

      node ->
        node
    end)
  end

  defp insert_into_body(body, expressions) do
    {meta, nodes} =
      case body do
        {:__block__, meta, nodes} -> {meta, nodes}
        nil -> {[], []}
        node -> {[], [node]}
      end

    index =
      nodes
      |> Enum.with_index(1)
      |> Enum.reduce(0, fn
        {{:use, _, _}, index}, _acc -> index
        _, acc -> acc
      end)

    {before, after_nodes} = Enum.split(nodes, index)

    {:__block__, meta, before ++ expressions ++ after_nodes}
  end
end
