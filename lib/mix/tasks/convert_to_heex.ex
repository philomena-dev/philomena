defmodule Mix.Tasks.ConvertToHeex do
  @moduledoc """
  Converts all slime files in the repository to HEEx.

  This file is substantially based on Slime's compiler, which can be found here:
      https://github.com/slime-lang/slime/blob/master/lib/slime/compiler.ex
  """

  use Mix.Task

  alias Slime.Parser.Nodes.{
    DoctypeNode,
    EExNode,
    EExCommentNode,
    HTMLCommentNode,
    HTMLNode,
    InlineHTMLNode,
    VerbatimTextNode
  }

  alias Slime.Doctype

  @void_elements ~w(
    area br col doctype embed hr img input link meta base param
    keygen source menuitem track wbr
  )

  def run(_) do
    Path.wildcard("lib/**/*.html.slime")
    |> Enum.sort()
    |> Enum.each(&format_file/1)

    :ok
  end

  defp format_file(filename) do
    Mix.shell().info(filename)

    formatted_content =
      filename
      |> File.read!()
      |> format_string()

    heex_filename = String.replace(filename, ".html.slime", ".html.heex")

    File.write!(heex_filename, [formatted_content])
    File.rm!(filename)
  end

  defp format_string(source) do
    source
    |> Slime.Parser.parse()
    |> flatten_tree()
    |> Enum.map(&compile/1)
    |> IO.iodata_to_binary()
  end

  defp flatten_tree(tags) do
    Enum.flat_map(tags, fn
      %EExNode{content: code, children: children, output: output, safe?: safe?} ->
        if safe? do
          raise "== operator used to include safe content in template; mark as raw in view instead"
        end

        opener = %EExNode{content: code, output: output}
        closer = %EExNode{content: "end"}

        # yes, this is really how slime does it
        if Regex.match?(~r/(fn.*->| do)\s*$/, code) do
          [opener | flatten_tree(children)] ++ [closer]
        else
          [opener | flatten_tree(children)]
        end

      %HTMLNode{name: name, children: children, attributes: attributes, closed: closed} ->
        if closed do
          raise "unexpected closed HTML tag"
        end

        opener = %HTMLNode{name: name, attributes: attributes}
        closer = %HTMLNode{name: name, closed: true}

        if name in @void_elements do
          if children != [] do
            raise "void element with children"
          end

          [opener]
        else
          [opener | flatten_tree(children)] ++ [closer]
        end

      node ->
        [node]
    end)
  end

  defp compile(%DoctypeNode{name: name}), do: [Doctype.for(name), "\n"]

  defp compile(%VerbatimTextNode{content: content}) do
    [String.trim(IO.iodata_to_binary(content)), "\n"]
  end

  defp compile(%HTMLNode{name: name} = tag) do
    attrs = Enum.map(tag.attributes, &render_attribute/1)
    tag_head = Enum.join([name | attrs])

    cond do
      tag.closed ->
        ["</", name, ">\n"]

      name in @void_elements ->
        ["<", tag_head, " />\n"]

      true ->
        ["<", tag_head, ">\n"]
    end
  end

  defp compile(%EExNode{content: code, output: output}) do
    if output do
      ["<%= ", code, " %>\n"]
    else
      ["<% ", code, " %>\n"]
    end
  end

  defp compile(%InlineHTMLNode{}) do
    raise "Inline HTML not supported"
  end

  defp compile(%HTMLCommentNode{content: content}) do
    ["<!-- ", raw(content), " -->\n"]
  end

  defp compile(%EExCommentNode{content: content}) do
    content
    |> raw()
    |> IO.iodata_to_binary()
    |> String.split("\n")
    |> Enum.map(&["<%!-- ", &1, " --%>\n"])
  end

  defp compile({:eex, eex}), do: ["<%= ", eex, " %>"]
  defp compile({:safe_eex, _eex}), do: raise("Safe EEx not supported")
  defp compile(raw), do: [raw]

  defp render_attribute({name, {safe_eex, content}}) do
    if safe_eex != :eex do
      raise "Unsupported attribute type '#{safe_eex}'"
    end

    case content do
      "true" ->
        " #{name}"

      "false" ->
        ""

      "nil" ->
        ""

      _ ->
        quoted_content = Code.string_to_quoted!(content)
        render_attribute_code(name, content, quoted_content)
    end
  end

  defp render_attribute({name, value}) do
    if value == true do
      " #{name}"
    else
      value =
        cond do
          is_binary(value) -> value
          is_list(value) -> Enum.join(value, " ")
          true -> value
        end

      ~s( #{name}="#{value}")
    end
  end

  defp render_attribute_code(name, _content, quoted)
       when is_number(quoted) or is_atom(quoted) do
    ~s[ #{name}="#{quoted}"]
  end

  defp render_attribute_code(name, _content, quoted) when is_list(quoted) do
    quoted
    |> Enum.map_join(" ", &Kernel.to_string/1)
    |> then(&~s[ #{name}="#{&1}"])
  end

  defp render_attribute_code(name, _content, quoted) when is_binary(quoted),
    do: ~s[ #{name}="#{quoted}"]

  # String with interpolation
  defp render_attribute_code(
         name,
         _content,
         {:<<>>, _, [{:"::", _, [{{:., _, [Kernel, :to_string]}, _, [line]}, _]}]}
       ) do
    ~s[ #{name}={#{Macro.to_string(line)}}]
  end

  defp render_attribute_code(name, content, _) do
    ~s[ #{name}={#{content}}]
  end

  defp raw(value) when is_list(value) do
    Enum.map(value, &raw/1)
  end

  defp raw({:eex, value}), do: "\#{" <> value <> "}"
  defp raw(value), do: value
end
