defmodule PhoenixKitSEO.Sitemap.Integration.BuildInputsUnreachableDbTest do
  @moduledoc """
  M8 of the review of #1118: the build reads the Crawlers noindex switch with a reader
  that raises when the database does not answer. `Settings.get_boolean_setting/2`
  answers its default, "off", for a failed read, and a build that took that for "off"
  published every URL of a site that asked not to be indexed.

  `async: true` and no `$callers` are both needed to deny a process the database
  (see `IndexNowUnreachableDbTest`).
  """
  use PhoenixKitSEO.ConnCase, async: true

  alias PhoenixKit.Modules.Languages
  alias PhoenixKitSEO.Sitemap.Generator

  defp without_db(fun) do
    Task.async(fn ->
      Process.delete(:"$callers")

      try do
        {:returned, fun.()}
      rescue
        error -> {:raised, error}
      catch
        :exit, reason -> {:exited, reason}
      end
    end)
    |> Task.await(5000)
  end

  test "Settings answers \"off\" for a read that failed; the build's reader raises" do
    assert {:returned, false} =
             without_db(fn ->
               PhoenixKit.Settings.get_boolean_setting("crawlers_no_index", false)
             end)

    refute match?(
             {:returned, _},
             without_db(fn -> Generator.read_boolean_setting!("crawlers_no_index") end)
           )
  end

  test "core's language reader answers \"one language\" for a failed read; the build's raises" do
    assert {:returned, false} = without_db(fn -> Languages.enabled?() end)
    result = without_db(fn -> Generator.read_languages() end)
    refute match?({:returned, _}, result)
    refute match?({:raised, %UndefinedFunctionError{}}, result)
  end
end
