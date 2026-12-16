defmodule Mix.Tasks.ConvertToComponents.ViewComponentizationPass do
  def rewrite(ast, rewrites, module) do
    Macro.prewalk(ast, fn
      {:render, meta, [aliases, {:__block__, _meta, [template_name]}, keyword]} ->
        case render_call_type(aliases, module, template_name, rewrites) do
          {:local, function} ->
            {function, meta, [{:%{}, [], keyword}]}

          {:remote, module, function} ->
            {{:., meta, [quote(do: unquote(module)), function]}, meta, [{:%{}, [], keyword}]}
        end

      node ->
        node
    end)
  end

  def render_call_type({:__aliases__, _meta, view_module}, module, template_name, rewrites) do
    view_module = Module.concat(view_module)
    rewrite = Map.fetch!(rewrites, view_module)
    function = Map.fetch!(rewrite.render_rewrites, template_name)

    if view_module == module do
      {:local, function}
    else
      {:remote, rewrite.new_module, function}
    end
  end
end
