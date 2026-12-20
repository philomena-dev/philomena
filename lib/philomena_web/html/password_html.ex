defmodule PhilomenaWeb.PasswordHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.CaptchaHTML
  embed_templates "password/*"
end
