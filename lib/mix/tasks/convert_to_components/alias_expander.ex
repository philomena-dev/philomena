defmodule Mix.Tasks.ConvertToComponents.AliasExpander do
  def module_list_to_candidate_set(module_list) do
    module_list
    |> Enum.map(&Module.split/1)
    |> Enum.map(fn m -> Enum.map(m, &String.to_atom/1) end)
    |> MapSet.new()
  end

  def expand(ast, %MapSet{} = candidates) do
    walk(ast, %{}, candidates)
  end

  defp walk({:__block__, meta, expressions}, aliases, candidates) do
    {expressions, _aliases} =
      Enum.reduce(expressions, {[], aliases}, fn expr, {acc, aliases} ->
        case statement(expr, aliases, candidates) do
          {:remove, aliases} ->
            {acc, aliases}

          {:keep, expr, aliases} ->
            {[expr | acc], aliases}
        end
      end)

    {:__block__, meta, Enum.reverse(expressions)}
  end

  defp walk({:__aliases__, meta, [head | tail]} = node, aliases, _) do
    case Map.fetch(aliases, head) do
      {:ok, parts} ->
        {:__aliases__, Keyword.delete(meta, :alias), parts ++ tail}

      :error ->
        node
    end
  end

  defp walk({form, meta, args}, aliases, candidates) when is_list(args) do
    {
      walk(form, aliases, candidates),
      meta,
      Enum.map(args, &walk(&1, aliases, candidates))
    }
  end

  defp walk({left, right}, aliases, candidates) do
    {
      walk(left, aliases, candidates),
      walk(right, aliases, candidates)
    }
  end

  defp walk(list, aliases, candidates) when is_list(list) do
    Enum.map(list, &walk(&1, aliases, candidates))
  end

  defp walk(node, _, _), do: node

  defp statement({:alias, meta, [{:__aliases__, _meta, parts} = target]}, aliases, candidates) do
    {:__aliases__, _alias_meta, expanded} = walk(target, aliases, candidates)
    name = List.last(parts)

    if MapSet.member?(candidates, expanded) do
      {:remove, Map.put(aliases, name, expanded)}
    else
      node = {:alias, meta, [walk(target, aliases, candidates)]}
      {:keep, node, Map.delete(aliases, name)}
    end
  end

  defp statement(node, aliases, candidates) do
    {:keep, walk(node, aliases, candidates), aliases}
  end
end
