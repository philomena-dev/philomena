defmodule Mix.Tasks.ConvertToComponents.Controller do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta

  # Passes
  alias Mix.Tasks.ConvertToComponents.ControllerRenderRewritePass
  alias Mix.Tasks.ConvertToComponents.ControllerViewAliasExpansionPass
  alias Mix.Tasks.ConvertToComponents.ControllerViewAliasRewritePass

  def transform(module, %Config{} = config, filename, rewrites) do
    %{
      delete: [filename],
      insert: [{filename, controller(module, config, filename, rewrites)}]
    }
  end

  defp controller(module, %Config{} = config, filename, rewrites) do
    source = File.read!(filename)

    {ast, comments} = Meta.string_to_quoted_with_comments!(source)

    ast
    |> ControllerViewAliasExpansionPass.rewrite(rewrites)
    |> ControllerRenderRewritePass.rewrite(module, rewrites)
    |> ControllerViewAliasRewritePass.rewrite(rewrites)
    |> Meta.quoted_to_string(config, comments: comments)
    |> IO.iodata_to_binary()
  end
end
