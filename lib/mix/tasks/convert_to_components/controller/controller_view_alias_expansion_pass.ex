defmodule Mix.Tasks.ConvertToComponents.ControllerViewAliasExpansionPass do
  alias Mix.Tasks.ConvertToComponents.AliasExpander

  def rewrite(ast, rewrites) do
    view_modules =
      rewrites
      |> Map.keys()
      |> AliasExpander.module_list_to_candidate_set()

    AliasExpander.expand(ast, view_modules)
  end
end
