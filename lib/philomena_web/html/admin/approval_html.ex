defmodule PhilomenaWeb.Admin.ApprovalHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML
  def truncated_ip_link(ip), do: PhilomenaWeb.Admin.ReportHTML.truncated_ip_link(ip)

  def image_thumb(conn, image) do
    PhilomenaWeb.ImageHTML.image_container(%{image: image, size: :thumb_tiny, conn: conn})
  end

  def class_for_image(%{processed: false}), do: "block--warning"
  def class_for_image(%{thumbnails_generated: false}), do: "block--warning"

  def class_for_image(%{image_is_animated: a, image_duration: d, image_format: "png"})
      when a or d > 0.04,
      do: "block--danger"

  def class_for_image(%{image_format: "svg"}), do: "block--warning"
  def class_for_image(%{image_format: f}) when f in ["webm", "gif"], do: "block--danger"
  def class_for_image(_), do: ""

  def warning_text(%{processed: false}), do: "(not processed)"
  def warning_text(%{thumbnails_generated: false}), do: "(not processed)"

  def warning_text(%{image_is_animated: a, image_duration: d, image_format: "png"})
      when a or d > 0.04,
      do: "(animated png)"

  def warning_text(%{image_format: "svg"}), do: "(svg)"
  def warning_text(%{image_format: f}) when f in ["webm", "gif"], do: "(video)"
  def warning_text(_), do: ""

  embed_templates "approval/*"
end
