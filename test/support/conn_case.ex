defmodule PhoenixKitSEO.ConnCase do
  @moduledoc """
  Test case for requests and LiveViews on the test endpoint
  (`PhoenixKitSEO.Test.Endpoint`): the sitemap paths at the root, as core's router
  dispatches them here, and Settings → Sitemap at `/admin/settings/sitemap`.

  `create_admin_user/0` and `log_in_user/2` stand in for core's: a real
  `phoenix_kit_users` row, signed in through the test session scope
  (`PhoenixKitSEO.LiveCase.put_test_scope/2`) that the test router's `on_mount` hook
  puts on the socket, the way core's admin `live_session` does in a host.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      @moduletag :integration
      @endpoint PhoenixKitSEO.Test.Endpoint

      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import PhoenixKitSEO.ConnCase

      alias PhoenixKitSEO.Test.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
    end
  end

  alias Ecto.Adapters.SQL.Sandbox
  alias PhoenixKitSEO.LiveCase
  alias PhoenixKitSEO.Test.Repo, as: TestRepo

  setup tags do
    pid = Sandbox.start_owner!(TestRepo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)

    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc "A real user with Owner rights on the sitemap. Returns `{user, nil}` like core's."
  def create_admin_user(email \\ nil) do
    opts = if email, do: [email: email], else: []
    {LiveCase.user_fixture(opts), nil}
  end

  @doc "Signs `user` in for the admin page."
  def log_in_user(conn, user) do
    LiveCase.put_test_scope(
      conn,
      LiveCase.fake_scope(user_uuid: user.uuid, email: user.email, permissions: ["sitemap"])
    )
  end
end
