defmodule PhoenixKitSEO.Sitemap.Sources.PublishingUnservedTest do
  @moduledoc """
  A Publishing group on one of core's route segments, created before such
  slugs were refused, is never served, so the sitemap must not list its
  listing or its posts: those URLs land on core's pages or 404.
  """
  # Not async: the stand-in is a module every test process would see.
  use ExUnit.Case, async: false

  alias PhoenixKitSEO.Sitemap.Sources.Publishing

  @groups_mod PhoenixKit.Modules.Publishing.Groups

  # Publishing is not a dependency, so its check is loaded for the test and removed
  # after it: left loaded, it hid from the other tests what an older Publishing gets.
  defp stub_groups(_context) do
    refute Code.ensure_loaded?(@groups_mod)

    Module.create(
      @groups_mod,
      quote do
        def core_route_segment?(slug), do: slug in ~w(users dashboard admin)
      end,
      Macro.Env.location(__ENV__)
    )

    on_exit(fn ->
      :code.purge(@groups_mod)
      :code.delete(@groups_mod)
    end)
  end

  defp included_slugs(groups),
    do: groups |> Publishing.included_groups() |> Enum.map(& &1["slug"])

  describe "with Publishing's check (0.24.0 and later)" do
    setup :stub_groups

    test "groups on a core route segment are left out" do
      groups = [
        %{"slug" => "blog", "name" => "Blog"},
        %{"slug" => "users", "name" => "Users"},
        %{"slug" => "dashboard", "name" => "Dashboard"},
        %{"slug" => "news", "name" => "News"}
      ]

      assert included_slugs(groups) == ["blog", "news"]
    end

    test "the group's own sitemap_exclude still applies" do
      groups = [
        %{"slug" => "blog", "settings" => %{"sitemap_exclude" => true}},
        %{"slug" => "news", "sitemap_exclude" => "true"},
        %{"slug" => "docs"}
      ]

      assert included_slugs(groups) == ["docs"]
    end

    test "a group without a slug is not asked about" do
      assert Publishing.included_groups([%{"name" => "Odd"}]) == [%{"name" => "Odd"}]
    end
  end

  test "an older Publishing, without the check, keeps its groups in the sitemap" do
    groups = [%{"slug" => "blog"}, %{"slug" => "news", "sitemap_exclude" => true}]

    assert included_slugs(groups) == ["blog"]
  end
end
