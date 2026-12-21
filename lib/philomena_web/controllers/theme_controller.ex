defmodule PhilomenaWeb.ThemeController do
  use PhilomenaWeb, :controller

  def index(conn, _params) do
    json(conn, PhilomenaWeb.SettingHTML.theme_paths())
  end
end
