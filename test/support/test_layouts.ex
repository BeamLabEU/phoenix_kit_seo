defmodule PhoenixKitSEO.Test.Layouts do
  @moduledoc """
  Minimal layouts for the LiveView test endpoint. Real layouts live in
  the host app and the phoenix_kit core — these just wrap LiveView
  content in an HTML shell so Phoenix.LiveViewTest can render it.

  `app/1` renders only the flashes. In a host, core's admin layout wraps the
  page in the admin chrome and renders the flashes; the page renders neither.
  """

  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="csrf-token" content={Phoenix.Controller.get_csrf_token()} />
        <title>Test</title>
      </head>
      <body>
        {@inner_content}
      </body>
    </html>
    """
  end

  # Stands in for core's admin layout: the flashes it renders, without the
  # sidebar and header, so any admin chrome in a render is the page's own.
  def app(assigns) do
    ~H"""
    <div :for={kind <- [:info, :error]} :if={msg = Phoenix.Flash.get(@flash, kind)} id={"flash-#{kind}"}>
      {msg}
    </div>
    {@inner_content}
    """
  end

  # Phoenix's error pipeline will try to render "<status>.html" from the
  # layouts module if a LiveView raises during mount. Forward everything
  # to a single generic template so tests get a readable error instead of
  # a `no template defined` crash.
  def render(_template, assigns) do
    ~H"""
    <html>
      <body>
        <h1>Error</h1>
        <pre>{inspect(assigns[:reason] || assigns[:conn])}</pre>
      </body>
    </html>
    """
  end
end
