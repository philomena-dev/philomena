defmodule PhilomenaWeb.Topic.PostHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.MarkdownHTML
  embed_templates "post/*"
end
