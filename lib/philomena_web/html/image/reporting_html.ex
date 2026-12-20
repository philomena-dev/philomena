defmodule PhilomenaWeb.Image.ReportingHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.DuplicateReportHTML
  alias PhilomenaWeb.ImageHTML
  embed_templates "reporting/*"
end
