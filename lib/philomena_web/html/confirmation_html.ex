defmodule PhilomenaWeb.ConfirmationHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.CaptchaHTML
  embed_templates "confirmation/*"
end
