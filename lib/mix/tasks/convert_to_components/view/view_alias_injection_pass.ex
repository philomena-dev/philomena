defmodule Mix.Tasks.ConvertToComponents.ViewAliasInjectionPass do
  alias Mix.Tasks.ConvertToComponents.AliasInjector

  def rewrite(ast, aliases) do
    aliases =
      aliases
      |> Enum.sort()
      |> Enum.map(fn module ->
        {:alias, [], [{:__aliases__, [], Enum.map(Module.split(module), &String.to_atom/1)}]}
      end)

    AliasInjector.insert_after_uses(ast, aliases)
  end
end
