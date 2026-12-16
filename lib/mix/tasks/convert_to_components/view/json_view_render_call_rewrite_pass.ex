defmodule Mix.Tasks.ConvertToComponents.JSONViewRenderCallRewritePass do
  def rewrite(ast, module, rewrites) do
    # Relies on JSON view render calls invoking render_one/4 or render_many/4
    Macro.prewalk(ast, fn
      {:render_many, _meta,
       [
         {_collection, _collection_meta, _} = collection,
         {:__aliases__, _alias_meta, view_module},
         {:__block__, _function_meta, [function]}
         | rest
       ]} ->
        view_module = Module.concat(view_module)
        rewrite = Map.fetch!(rewrites, view_module)
        function = Map.fetch!(rewrite.render_rewrites, function)
        %{singular: singular, abbrv: abbrv} = inflect_module(view_module)

        resource_map =
          singular
          |> String.to_atom()
          |> then(&{:%{}, [], [{{:__block__, [format: :keyword], [&1]}, abbrv}]})

        if view_module == module do
          quote do
            Enum.map(unquote(collection), fn unquote(abbrv) ->
              Map.merge(unquote(rest), unquote(resource_map))
              |> unquote(function)()
            end)
          end
        else
          aliases =
            {:__aliases__, [], Enum.map(Module.split(rewrite.new_module), &String.to_atom/1)}

          quote do
            Enum.map(unquote(collection), fn unquote(abbrv) ->
              Map.merge(unquote(rest), unquote(resource_map))
              |> unquote(aliases).unquote(function)()
            end)
          end
        end

      {:render_one, _meta,
       [
         {_resource, _resource_meta, _} = resource,
         {:__aliases__, _alias_meta, view_module},
         {:__block__, _function_meta, [function]}
         | rest
       ]} ->
        view_module = Module.concat(view_module)
        rewrite = Map.fetch!(rewrites, view_module)
        function = Map.fetch!(rewrite.render_rewrites, function)
        %{singular: singular} = inflect_module(view_module)

        resource_map =
          singular
          |> String.to_atom()
          |> then(&{:%{}, [], [{{:__block__, [format: :keyword], [&1]}, resource}]})

        if view_module == module do
          quote do
            Map.merge(unquote(rest), unquote(resource_map))
            |> unquote(function)()
          end
        else
          aliases =
            {:__aliases__, [], Enum.map(Module.split(rewrite.new_module), &String.to_atom/1)}

          quote do
            Map.merge(unquote(rest), unquote(resource_map))
            |> unquote(aliases).unquote(function)()
          end
        end

      node ->
        node
    end)
  end

  defp inflect_module(module) do
    singular =
      module
      |> Module.split()
      |> List.last()
      |> String.replace(~r/View\z/, "")
      |> Macro.underscore()

    abbrv =
      singular
      |> String.first()
      |> String.to_atom()
      |> then(&{&1, [], Elixir})

    %{
      singular: singular,
      abbrv: abbrv
    }
  end
end
