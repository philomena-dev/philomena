defmodule Mix.Tasks.ConvertToComponents.ViewComponentInjectionPass do
  def rewrite(ast, rewrites, module, templates) do
    rewrite = Map.fetch!(rewrites, module)

    inlines =
      Enum.map(templates, fn {name, source} ->
        contents =
          {:sigil_H, [delimiter: ~s{"""}], [{:<<>>, [indentation: 4], [source <> "\n"]}, []]}

        quote do
          def unquote(name)(assigns) do
            unquote(contents)
          end
        end
      end)

    embed_directive =
      quote do
        embed_templates unquote(rewrite.embed_directive_glob)
      end

    quoted_exprs =
      if rewrite.embeds_templates? do
        inlines ++ [embed_directive]
      else
        inlines
      end

    Macro.postwalk(ast, fn
      {:defmodule, meta, [name, [{do_key, body}]]} = node ->
        case do_key do
          {:__block__, _do_meta, [:do]} ->
            new_body =
              case body do
                {:__block__, block_meta, expressions} ->
                  {:__block__, block_meta, expressions ++ quoted_exprs}

                expression ->
                  {:__block__, [], [expression | quoted_exprs]}
              end

            {:defmodule, meta, [name, [{do_key, new_body}]]}

          _ ->
            node
        end

      node ->
        node
    end)
  end
end
