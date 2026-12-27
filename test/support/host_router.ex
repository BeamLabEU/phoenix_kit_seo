defmodule PhoenixKitSEO.Test.HostRouter do
  @moduledoc """
  A host's router: core's `phoenix_kit_routes()`, compiled with this package loaded,
  as in a host that depends on it. Only read with `Phoenix.Router.route_info/4`, to
  see where core sends the sitemap paths; never mounted on the test endpoint.
  """
  use Phoenix.Router

  import Phoenix.LiveView.Router
  import PhoenixKitWeb.Integration
  import PhoenixKitWeb.Users.Auth

  # In a host this package is a dependency, compiled before the router. Here both
  # compile in one pass: `require` makes this module wait for it, so core's macro
  # finds it loaded.
  require PhoenixKitSEO

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:fetch_live_flash)
    plug(:protect_from_forgery)
    plug(:fetch_phoenix_kit_current_user)
  end

  phoenix_kit_routes()
end
