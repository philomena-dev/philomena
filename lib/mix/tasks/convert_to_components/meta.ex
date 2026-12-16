defmodule Mix.Tasks.ConvertToComponents.Meta do
  alias Mix.Tasks.ConvertToComponents.Config

  alias Phoenix.LiveView.HTMLAlgebra
  alias Phoenix.LiveView.TagEngine.Parser
  alias Phoenix.LiveView.TagEngine.Tokenizer

  def open_module!(module) do
    which = :code.which(module)
    {:ok, {_, [{_, {_, a}}]}} = :beam_lib.chunks(which, [:abstract_code])
    {:ok, module, binary} = :compile.forms(a, [:export_all])
    {:module, module} = :code.load_binary(module, which, binary)
    module
  end

  def resolve_modules(paths) do
    paths =
      Map.new(paths, fn path ->
        {Path.expand(path), {path, []}}
      end)

    Mix.Project.compile_path()
    |> Path.join("*.beam")
    |> Path.wildcard()
    |> Enum.reduce(paths, fn beam, acc ->
      case :beam_lib.chunks(String.to_charlist(beam), [:compile_info]) do
        {:ok, {module, [compile_info: info]}} ->
          case Keyword.get(info, :source) do
            nil ->
              acc

            source ->
              expanded_path = Path.expand(to_string(source))

              if Map.has_key?(acc, expanded_path) do
                Map.update!(acc, expanded_path, fn {path, modules} ->
                  {path, [module | modules]}
                end)
              else
                acc
              end
          end

        _ ->
          acc
      end
    end)
    |> Map.new(fn {_expanded_path, {path, modules}} ->
      {path, modules}
    end)
  end

  def string_to_quoted_with_comments!(code) do
    opts = [
      literal_encoder: &{:ok, {:__block__, &2, [&1]}},
      token_metadata: true,
      unescape: false,
      columns: true
    ]

    Code.string_to_quoted_with_comments!(code, opts)
  end

  def quoted_to_string(ast, %Config{} = config, opts) do
    opts =
      config.ex_formatter_opts
      |> Keyword.merge(escape: false)
      |> Keyword.merge(opts)

    ast
    |> Code.quoted_to_algebra(opts)
    |> Inspect.Algebra.format(config.ex_line_length)
    |> IO.iodata_to_binary()
  end

  def parse_heex!(source, %Config{html_formatter: html_formatter}) do
    # Cached in config:
    #   html_formatter = Meta.open_module!(Phoenix.LiveView.HTMLFormatter)

    {:ok, result} =
      source
      |> Parser.parse(
        tag_handler: Phoenix.LiveView.HTMLEngine,
        file: "nofile",
        skip_macro_components: true,
        trim_leading: &Tokenizer.trim_leading/1,
        split_comments: true,
        prune_text_after_slots: false,
        process_buffer: &html_formatter.process_buffer/1
      )

    result.nodes
  end

  def heex_prewalk(nodes, fun) when is_function(fun, 1) do
    {nodes, []} = heex_prewalk(nodes, [], fn node, _acc -> {fun.(node), []} end)
    nodes
  end

  def heex_prewalk(nodes, acc, fun) when is_function(fun, 2) do
    {nodes, acc} =
      Enum.reduce(nodes, {[], acc}, fn node, {nodes, acc} ->
        {node, acc} = fun.(node, acc)

        {node, acc} =
          case node do
            {:block, type, name, attributes, children, open_meta, close_meta} ->
              {children, acc} = heex_prewalk(children, acc, fun)
              {{:block, type, name, attributes, children, open_meta, close_meta}, acc}

            {:eex_block, code, clauses, meta} ->
              {clauses, acc} =
                Enum.reduce(clauses, {[], acc}, fn {children, close, close_meta},
                                                   {clauses, acc} ->
                  {children, acc} = heex_prewalk(children, acc, fun)
                  {[{children, close, close_meta} | clauses], acc}
                end)

              {{:eex_block, code, Enum.reverse(clauses), meta}, acc}

            _ ->
              {node, acc}
          end

        {[node | nodes], acc}
      end)

    {Enum.reverse(nodes), acc}
  end

  def heex_to_string(
        nodes,
        %Config{heex_line_length: heex_line_length, html_formatter: html_formatter},
        source
      ) do
    newlines = :binary.matches(source, ["\r\n", "\n"])

    opts = [
      attribute_formatters: %{},
      tag_formatters: %{}
    ]

    nodes
    |> html_formatter.transform_tree(source, newlines, opts)
    |> HTMLAlgebra.build(opts)
    |> Inspect.Algebra.format(heex_line_length)
    |> IO.iodata_to_binary()
  end
end
