defmodule Mix.Tasks.ConvertToComponents.TemplateAliasRewritePass do
  alias Mix.Tasks.ConvertToComponents.Meta
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.ViewAliasRewritePass

  def rewrite(nodes, %Config{} = config, rewrites) do
    config = %{config | ex_line_length: config.heex_line_length}

    Meta.heex_prewalk(nodes, fn
      {tag, code, meta} when tag in [:body_expr, :eex] ->
        {ast, comments} = Meta.string_to_quoted_with_comments!(code)
        ast = ViewAliasRewritePass.rewrite(ast, rewrites)
        code = Meta.quoted_to_string(ast, config, comments: comments)

        {tag, code, meta}

      node ->
        node
    end)
  end
end
