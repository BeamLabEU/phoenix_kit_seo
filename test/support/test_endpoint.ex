defmodule PhoenixKitSEO.Test.Endpoint do
  @moduledoc """
  Minimal Phoenix.Endpoint used by the LiveView test suite.

  `phoenix_kit_seo` is a library — in production it borrows the
  host app's endpoint and router. For tests we spin up a tiny endpoint
  + router (`PhoenixKitSEO.Test.Router`) so `Phoenix.LiveViewTest`
  can drive our LiveViews through `live/2` with real URLs.
  """

  use Phoenix.Endpoint, otp_app: :phoenix_kit_seo

  @session_options [
    store: :cookie,
    key: "_phoenix_kit_seo_test_key",
    signing_salt: "seo-test-salt",
    same_site: "Lax"
  ]

  socket("/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]])

  plug(Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: JSON
  )

  plug(Plug.Session, @session_options)
  plug(PhoenixKitSEO.Test.Router)
end
