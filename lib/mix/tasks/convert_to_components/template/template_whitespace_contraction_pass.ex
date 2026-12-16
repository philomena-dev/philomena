defmodule Mix.Tasks.ConvertToComponents.TemplateWhitespaceContractionPass do
  alias Mix.Tasks.ConvertToComponents.Meta

  def rewrite(nodes) do
    Meta.heex_prewalk(nodes, fn
      {:block, :tag, tag_name, block_meta, [{:text, text, text_meta}], open_meta, close_meta} =
          node ->
        with {:ok, {stripped, meta}} <- strip(text, text_meta) do
          {:block, :tag, tag_name, block_meta, [{:text, stripped, meta}], open_meta, close_meta}
        else
          _ ->
            node
        end

      node ->
        node
    end)
  end

  defp strip(text, %{newlines_before_text: 1, newlines_after_text: 1}) do
    text =
      text
      |> String.replace(~r/\A\n/m, "")
      |> String.replace(~r/\n\s*\z/m, "")
      |> String.trim()

    if String.contains?(text, "\n") do
      :error
    else
      {:ok, {text, %{newlines_before_text: 0, newlines_after_text: 0}}}
    end
  end

  defp strip(_text, _text_meta) do
    :error
  end
end
