defmodule Mix.Tasks.ConvertToComponents.ControllerRenderRewritePass do
  def rewrite(ast, module, rewrites) do
    default_view =
      module
      |> to_string()
      |> String.replace(~r/Controller\z/, "View")
      |> String.to_atom()

    # Here I take advantage of the fact that all put_view calls occur in a pipeline,
    # and thus pretraversal will identify the correct view. If that were not the case,
    # this pass wouldn't work.

    {ast, _} =
      Macro.prewalk(ast, default_view, fn
        {:put_view, _meta, [{:__aliases__, _alias_meta, module}]} = node, _view ->
          {node, Module.concat(module)}

        {:render, meta, [{:__block__, block_meta, [template_name]} | rest]}, view ->
          node =
            replace_template_name(
              &{:render, meta, [{:__block__, block_meta, [&1]} | rest]},
              template_name,
              rewrites,
              view
            )

          {node, default_view}

        {:render, meta,
         [{:conn, conn_meta, nil}, {:__block__, block_meta, [template_name]} | rest]},
        view ->
          node =
            replace_template_name(
              &{:render, meta, [{:conn, conn_meta, nil}, {:__block__, block_meta, [&1]} | rest]},
              template_name,
              rewrites,
              view
            )

          {node, default_view}

        {:put_view, _meta, _args} = node, _view ->
          raise "#{inspect(module)}: Unhandled put_view case: #{inspect(node)}"

        {:render, _meta, _args} = node, _view ->
          raise "#{inspect(module)}: Unhandled render case: #{inspect(node)}"

        node, view ->
          {node, view}
      end)

    ast
  end

  defp replace_template_name(fun, template_name, rewrites, view) do
    # Some controllers already use atom keys for rendering, so those are preserved.
    if is_atom(template_name) do
      fun.(template_name)
    else
      rewrite = Map.fetch!(rewrites, view)
      component_name = Map.fetch!(rewrite.render_rewrites, template_name)
      fun.(component_name)
    end
  end
end
