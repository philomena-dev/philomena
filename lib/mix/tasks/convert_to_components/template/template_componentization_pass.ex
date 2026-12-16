defmodule Mix.Tasks.ConvertToComponents.TemplateComponentizationPass do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta
  alias Mix.Tasks.ConvertToComponents.ViewComponentizationPass

  @fake_meta %{line: 1, column: 1}

  def rewrite(nodes, %Config{} = config, rewrites, module) do
    config = %{config | ex_line_length: config.heex_line_length}

    Meta.heex_prewalk(nodes, fn
      {:body_expr, code, meta} ->
        rewrite_render_in_body_expr(code, meta, rewrites, module)

      {:eex, code, meta} ->
        {ast, comments} = Meta.string_to_quoted_with_comments!(code)
        ast = ViewComponentizationPass.rewrite(ast, rewrites, module)
        code = Meta.quoted_to_string(ast, config, comments: comments)

        {:eex, code, meta}

      node ->
        node
    end)
  end

  defp rewrite_render_in_body_expr(code, meta, rewrites, module) do
    case Code.string_to_quoted!(code) do
      {:render, _meta, [aliases, template_name, keyword]} ->
        attributes = keyword_to_attributes(keyword)

        case ViewComponentizationPass.render_call_type(aliases, module, template_name, rewrites) do
          {:local, function} ->
            {:self_close, :local_component, "#{function}", attributes,
             %{closing: :self, tag_name: ".#{function}", line: 1}}

          {:remote, view_module, function} ->
            if String.starts_with?(to_string(function), "_") do
              IO.warn(
                "Phoenix LiveView does not permit remote function components " <>
                  "to start with underscores, resulting template will not compile. " <>
                  "Found in #{module} as:\n#{code}"
              )
            end

            {
              :self_close,
              :remote_component,
              "#{inspect(view_module)}.#{function}",
              attributes,
              %{closing: :self, tag_name: "#{inspect(view_module)}.#{function}", line: 1}
            }
        end

      {:render, _meta, _args} ->
        raise "Invalid render expression. Use render/3 with " <>
                "keyword arguments in trailing position. Found in #{module} as:\n#{code}"

      _ ->
        {:body_expr, code, meta}
    end
  end

  defp keyword_to_attributes(keyword) do
    Enum.map(keyword, fn {key, quoted_value} ->
      if is_binary(quoted_value) do
        {to_string(key), {:string, quoted_value, @fake_meta}, @fake_meta}
      else
        value = Macro.to_string(quoted_value)
        {to_string(key), {:expr, value, @fake_meta}, @fake_meta}
      end
    end)
  end
end
