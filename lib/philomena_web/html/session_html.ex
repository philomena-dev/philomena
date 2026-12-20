defmodule PhilomenaWeb.SessionHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.CaptchaHTML
  embed_templates "session/*"
end
