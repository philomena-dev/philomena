defmodule Mix.Tasks.ConvertToComponents.Config do
  alias Mix.Tasks.ConvertToComponents.Meta

  @enforce_keys [
    :web_name,
    :web_module_fragment,
    :excluded_view_files,
    :excluded_controller_files,
    :core_components_view_file,
    :layout_view_file,
    :ex_line_length,
    :heex_line_length,
    :html_formatter,
    :ex_formatter_opts
  ]
  defstruct @enforce_keys

  def new do
    html_formatter = Meta.open_module!(Phoenix.LiveView.HTMLFormatter)
    {_formatter_fn, formatter_opts} = Mix.Tasks.Format.formatter_for_file("lib/example.ex")
    formatter_opts = Keyword.take(formatter_opts, [:locals_without_parens])

    %__MODULE__{
      web_name: "philomena_web",
      web_module_fragment: :PhilomenaWeb,
      excluded_view_files: [],
      excluded_controller_files: [
        "lib/philomena_web/controllers/api/rss/watched_controller.ex"
      ],
      core_components_view_file: "lib/philomena_web/views/app_view.ex",
      layout_view_file: "lib/philomena_web/views/layout_view.ex",
      ex_line_length: 98,
      heex_line_length: 300,
      html_formatter: html_formatter,
      ex_formatter_opts: formatter_opts
    }
  end
end
