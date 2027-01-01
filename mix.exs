defmodule PhoenixKitSEO.MixProject do
  use Mix.Project

  @version "0.2.0"
  @source_url "https://github.com/BeamLabEU/phoenix_kit_seo"

  def project do
    [
      app: :phoenix_kit_seo,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),

      # Hex
      description:
        "SEO for PhoenixKit: the XML and HTML sitemap, stored in the database, with IndexNow",
      package: package(),

      # Dialyzer
      dialyzer: [plt_add_apps: [:phoenix_kit, :mix], ignore_warnings: ".dialyzer_ignore.exs"],

      # Docs
      name: "PhoenixKitSEO",
      source_url: @source_url,
      docs: docs()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :gettext, :phoenix_kit]
    ]
  end

  # test/support/ is compiled only in :test so DataCase and TestRepo
  # don't leak into the published package.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [
      quality: ["format", "credo --strict", "dialyzer"],
      "quality.ci": ["format --check-formatted", "credo --strict", "dialyzer"],
      precommit: [
        "compile --force --warnings-as-errors",
        # The catalogue holds every string of the page. A fresh VM, because
        # extraction forces a second compile.
        "cmd mix gettext.extract --check-up-to-date",
        "deps.unlock --check-unused",
        # Scan for retired Hex deps. Run via `cmd` so Hex bootstraps in a fresh
        # process — the hex.* archive tasks aren't resolvable via Mix.Task.run
        # inside an alias.
        "cmd mix hex.audit",
        "quality.ci",
        # `mix hex.publish` builds the docs: a broken reference fails here,
        # not in the middle of a release.
        "docs --warnings-as-errors"
      ],
      "test.setup": [
        "ecto.create --quiet -r PhoenixKitSEO.Test.Repo"
      ],
      "test.reset": [
        "ecto.drop --quiet -r PhoenixKitSEO.Test.Repo",
        "test.setup"
      ]
    ]
  end

  # phoenix_kit deps resolve from Hex by default. For cross-repo work against a
  # local checkout, export <APP>_PATH — e.g. PHOENIX_KIT_PATH=../phoenix_kit or
  # PHOENIX_KIT_AI_PATH=../phoenix_kit_ai. Unset => the published pin, so
  # mix hex.publish is unaffected.
  #
  # <APP>_FLOOR=1 resolves exactly the requirement's floor (`>= 3.15.0 and …`
  # becomes `== 3.15.0`). mix.lock pins core at the floor so the suite proves
  # the code against the oldest core it admits; a plain `mix deps.update --all`
  # moves it off. Update with `PHOENIX_KIT_FLOOR=1 mix deps.update --all`
  # instead (test/core_pin_conformance_test.exs fails on a lock off the floor).
  defp pk_dep(app, requirement, opts \\ []) do
    prefix = String.upcase(Atom.to_string(app))

    requirement =
      if System.get_env(prefix <> "_FLOOR"), do: floor_of(requirement), else: requirement

    case System.get_env(prefix <> "_PATH") do
      nil when opts == [] -> {app, requirement}
      nil -> {app, requirement, opts}
      path -> {app, [path: path, override: true] ++ opts}
    end
  end

  defp floor_of(requirement) do
    case Regex.run(~r/>=\s*(\d+\.\d+\.\d+)/, requirement) do
      [_match, floor] -> "== " <> floor
      nil -> requirement
    end
  end

  defp deps do
    [
      # PhoenixKit provides the Module behaviour, the Settings API, the router that
      # dispatches the sitemap paths, and the sitemap source contract every content
      # module implements (`PhoenixKit.Modules.Sitemap.Sources.Source`, `UrlEntry`,
      # `RouteResolver`, `LocalePath`), which stay in core. The floor never goes
      # below 3.14.0, the first core that steps aside for this package: on an
      # older one both sitemaps would run. It is 3.15.0 for `Migrations.ModuleChain`,
      # which reads the table version, and `Utils.Date.for_viewer/3`.
      pk_dep(:phoenix_kit, ">= 3.15.0 and < 4.0.0"),
      # Build MDEx's Rust NIF from source on OTP versions it ships no
      # compatible precompiled NIF for — same escape hatch core's mix.exs
      # carries: MDEx's force_build requires rustler itself, not just
      # rustler_precompiled. Optional: pulled only to compile the NIF.
      {:rustler, ">= 0.0.0", optional: true},

      # LiveView is needed for the admin page.
      {:phoenix_live_view, "~> 1.1"},
      # The build and IndexNow run as Oban jobs; IndexNow posts with Req.
      # Core brings both, but a module names what it calls directly.
      {:oban, "~> 2.20"},
      {:req, "~> 0.5"},

      # The module's own Gettext backend (PhoenixKitSEO.Gettext); its
      # catalogue ships in priv/gettext, which is why `priv` is in `files:`.
      {:gettext, "~> 1.0"},

      # Optional: add ex_doc for generating documentation
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},

      # Code quality
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},

      # HTML parser for Phoenix.LiveViewTest in LiveView smoke tests
      {:lazy_html, ">= 0.1.0", only: :test}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "https://hexdocs.pm/phoenix_kit_seo/changelog.html"
      },
      files: ~w(lib priv .formatter.exs mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      # Tags in this repo are bare version numbers, not v-prefixed — a "v" ref
      # points at a tag that does not exist and 404s every HexDocs source link.
      source_ref: @version,
      extras: ["README.md", "CHANGELOG.md", "LICENSE"],
      groups_for_modules: [
        Sources: ~r/^PhoenixKitSEO\.Sitemap\.Sources\./,
        Storage: ~r/^PhoenixKitSEO\.Sitemap\.(Store|LocalStore|FileStorage|SitemapFile)/,
        Web: ~r/^PhoenixKitSEO\.Sitemap\.Web\./
      ]
    ]
  end
end
