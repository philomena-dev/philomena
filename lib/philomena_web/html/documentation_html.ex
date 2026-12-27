defmodule PhilomenaWeb.DocumentationHTML do
  use PhilomenaWeb, :html

  @field_types %{
    bool: "Boolean",
    date: "Date/Time Range",
    float: "Decimal Range",
    int: "Integer Range",
    numeric: "Numeric Literal",
    ip: "IP Address",
    literal: "Literal",
    ngram: "Full Text",
    custom: "Meta"
  }

  attr :route, :any, required: true

  slot :field, required: true do
    attr :name, :string, required: true
    attr :type, :atom, required: true, values: Map.keys(@field_types)
    attr :examples, :list, required: true
    attr :default, :atom
  end

  defp field_table(assigns) do
    ~H"""
    <div class="documentation-table-container">
      <table class="table documentation-table">
        <thead>
          <tr>
            <th>Field</th>
            <th>Type</th>
            <th>Description</th>
            <th>Example</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={field <- @field}>
            <td><code>{field.name}</code></td>
            <td>{field_type_label(field.type)}</td>
            <td>{render_slot(field)}</td>
            <td>
              <ul class="documentation-table__examples">
                <li :for={query <- field.examples} class="documentation-table__example">
                  <code>{link(query, to: @route.(query))}</code>
                </li>
              </ul>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  defp field_type_label(type) do
    Map.fetch!(@field_types, type)
  end

  embed_templates "documentation/*"
end
