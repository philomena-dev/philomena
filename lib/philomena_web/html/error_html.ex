defmodule PhilomenaWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """

  use PhilomenaWeb, :html

  alias PhilomenaWeb.Layouts

  import Layouts,
    only: [
      stylesheet_path: 2,
      light_stylesheet_path: 1,
      viewport_meta_tag: 1
    ]

  @codes %{
    400 => {"Bad Request", "Couldn't process your request!"},
    403 => {"Forbidden", "Not allowed to access this page (are your cookies enabled?)"},
    404 => {"Not Found", "Couldn't find what you were looking for!"},
    500 => {"Internal Error", "Couldn't process your request!"}
  }

  def render(_template, assigns) do
    {short_msg, long_msg} = @codes[assigns.status] || @codes[500]

    show(%{
      conn: assigns.conn,
      status: assigns.status,
      short_msg: short_msg,
      long_msg: long_msg
    })
  end

  embed_templates "error/*"
end
