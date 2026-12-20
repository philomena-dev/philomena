defmodule PhilomenaWeb.Profile.ScratchpadHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.MarkdownHTML
  embed_templates "scratchpad/*"
end
