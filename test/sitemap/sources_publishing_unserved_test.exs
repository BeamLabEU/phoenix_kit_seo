defmodule PhoenixKit.Modules.Publishing.Groups do
  @moduledoc """
  Stand-in for Publishing's `Groups.core_route_segment?/1` (Publishing is not
  a dependency here): the slugs Publishing does not serve because core's own
  routes hold that first segment.
  """
  def core_route_segment?(slug), do: slug in ~w(users dashboard admin)
end

defmodule PhoenixKitSEO.Sitemap.Sources.PublishingUnservedTest do
  @moduledoc """
  A Publishing group on one of core's route segments, created before such
  slugs were refused, is never served, so the sitemap must not list its
  listing or its posts: those URLs land on core's pages or 404.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitSEO.Sitemap.Sources.Publishing

  test "groups on a core route segment are left out" do
    groups = [
      %{"slug" => "blog", "name" => "Blog"},
      %{"slug" => "users", "name" => "Users"},
      %{"slug" => "dashboard", "name" => "Dashboard"},
      %{"slug" => "news", "name" => "News"}
    ]

    assert Publishing.included_groups(groups) |> Enum.map(& &1["slug"]) == ["blog", "news"]
  end

  test "the group's own sitemap_exclude still applies" do
    groups = [
      %{"slug" => "blog", "settings" => %{"sitemap_exclude" => true}},
      %{"slug" => "news", "sitemap_exclude" => "true"},
      %{"slug" => "docs"}
    ]

    assert Publishing.included_groups(groups) |> Enum.map(& &1["slug"]) == ["docs"]
  end

  test "a group without a slug is not asked about" do
    assert Publishing.included_groups([%{"name" => "Odd"}]) == [%{"name" => "Odd"}]
  end
end
