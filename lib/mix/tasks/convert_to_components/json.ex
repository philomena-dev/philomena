defmodule Mix.Tasks.ConvertToComponents.JSON do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta
  alias Mix.Tasks.ConvertToComponents.Rewrite

  # Passes
  alias Mix.Tasks.ConvertToComponents.JSONViewAliasContractionPass
  alias Mix.Tasks.ConvertToComponents.JSONViewRenderClauseRewritePass
  alias Mix.Tasks.ConvertToComponents.JSONViewRenderCallRewritePass
  alias Mix.Tasks.ConvertToComponents.JSONViewStripUsePass
  alias Mix.Tasks.ConvertToComponents.ViewAliasExpansionPass
  alias Mix.Tasks.ConvertToComponents.ViewAliasRewritePass
  alias Mix.Tasks.ConvertToComponents.ViewAliasInjectionPass

  def transform(module, %Rewrite{} = rewrite, %Config{} = config, rewrites) do
    %{
      delete: [rewrite.old_view_path],
      insert: [{rewrite.new_module_path, view(module, config, rewrite.old_view_path, rewrites)}]
    }
  end

  defp view(module, %Config{} = config, filename, rewrites) do
    source = File.read!(filename)

    {ast, comments} = Meta.string_to_quoted_with_comments!(source)

    {ast, aliases} =
      ast
      |> JSONViewRenderClauseRewritePass.rewrite(module, rewrites)
      |> JSONViewStripUsePass.rewrite()
      |> ViewAliasExpansionPass.rewrite(rewrites)
      |> JSONViewRenderCallRewritePass.rewrite(module, rewrites)
      |> ViewAliasRewritePass.rewrite(rewrites)
      |> JSONViewAliasContractionPass.rewrite(config)

    ast
    |> ViewAliasInjectionPass.rewrite(aliases)
    |> Meta.quoted_to_string(config, comments: comments)
    |> IO.iodata_to_binary()
  end
end
