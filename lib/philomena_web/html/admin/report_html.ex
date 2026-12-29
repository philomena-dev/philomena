defmodule PhilomenaWeb.Admin.ReportHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.DocumentationHTML
  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.ProfileHTML
  alias PhilomenaWeb.ReportHTML
  alias PhilomenaWeb.TagHTML
  alias PhilomenaWeb.UserAttributionHTML
  alias Philomena.Images.Image
  alias Philomena.Comments.Comment

  defp report_target(report),
    do: ReportHTML.report_target(report)

  defp link_to_target(target),
    do: ReportHTML.link_to_target(target)

  defp report_row_class(report),
    do: ReportHTML.report_row_class(report)

  defp pretty_state(report),
    do: ReportHTML.pretty_state(report)

  defp user_abbrv(user),
    do: ProfileHTML.user_abbrv(user)

  defp current?(current_user, user),
    do: ProfileHTML.current?(current_user, user)

  def truncate(<<string::binary-size(50), _rest::binary>>), do: string <> "..."
  def truncate(string), do: string

  def truncated_ip_link(ip) do
    case to_string(ip) do
      <<string::binary-size(25), _rest::binary>> = ip ->
        link(string <> "...", to: ~p"/ip_profiles/#{ip}")

      ip ->
        link(ip, to: ~p"/ip_profiles/#{ip}")
    end
  end

  def ordered_tags(tags) do
    Enum.sort_by(tags, & &1.name)
  end

  defp reported_image(%Image{} = image), do: {:image, image}
  defp reported_image(%Comment{image: image}), do: {:image, image}
  defp reported_image(_), do: nil

  embed_templates "report/*"
end
