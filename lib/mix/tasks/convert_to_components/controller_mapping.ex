defmodule Mix.Tasks.ConvertToComponents.ControllerMapping do
  alias Mix.Tasks.ConvertToComponents.Config
  alias Mix.Tasks.ConvertToComponents.Meta

  def generate(%Config{} = config) do
    controllers =
      "lib/#{config.web_name}/controllers/**/*_controller.ex"
      |> Path.wildcard()
      |> Enum.sort()
      |> Kernel.--(config.excluded_controller_files)

    controller_modules = Meta.resolve_modules(controllers)

    Map.new(controllers, fn controller_path ->
      [controller_module] = Map.fetch!(controller_modules, controller_path)
      {controller_module, controller_path}
    end)
  end
end
