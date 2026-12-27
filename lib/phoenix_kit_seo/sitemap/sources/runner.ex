defmodule PhoenixKitSEO.Sitemap.Sources.Runner do
  @moduledoc """
  Reads sitemap sources for the build.

  Every source implements core's `PhoenixKit.Modules.Sitemap.Sources.Source`
  behaviour, whose moduledoc is the reference for writing one. This module is
  the build's side of it: whether a module is a usable source, its file name and
  sub-sitemaps, and reading it (`safe_collect/2`, `safe_stream/2`) so that a
  source that raises or exits is reported to the build instead of crashing it.

  What the build does with a failed source: a stream that raises while being
  read, or a `collect/1` that raises, keeps the build from replacing the
  published sitemap (the previous one keeps being served, and the job
  retries). When nothing has been published yet, the build is published
  without that source and the failure is shown on the admin page and in the
  doctor (see `PhoenixKitSEO.Sitemap.Generator`).
  """

  require Logger

  alias PhoenixKit.Modules.Sitemap.Sources.Source
  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @typedoc "A source-specific setting for the admin UI (core's `Source.settings_field/0`)."
  @type settings_field :: Source.settings_field()

  @doc """
  Helper function to check if a source module is valid.
  """
  @spec valid_source?(module()) :: boolean()
  def valid_source?(module) when is_atom(module) do
    case Code.ensure_loaded(module) do
      {:module, _} ->
        function_exported?(module, :source_name, 0) and
          function_exported?(module, :enabled?, 0) and
          (function_exported?(module, :collect, 1) or function_exported?(module, :stream, 1))

      {:error, _} ->
        false
    end
  end

  def valid_source?(_), do: false

  @doc """
  True when the source implements `stream/1` (and is therefore read lazily,
  never through `collect/1`).
  """
  @spec streaming?(module()) :: boolean()
  def streaming?(module) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :stream, 1)
  end

  def streaming?(_), do: false

  @doc """
  Returns the sitemap filename for a source module.

  Calls the optional `sitemap_filename/0` callback if implemented,
  otherwise returns `"sitemap-\#{source_name()}"`.
  """
  @spec get_sitemap_filename(module()) :: String.t()
  def get_sitemap_filename(source_module) do
    if function_exported?(source_module, :sitemap_filename, 0) do
      source_module.sitemap_filename()
    else
      "sitemap-#{source_module.source_name()}"
    end
  end

  @doc """
  Returns sub-sitemaps for a source module, or nil if not implemented.
  """
  @spec get_sub_sitemaps(module(), keyword()) :: [{String.t(), [UrlEntry.t()]}] | nil
  def get_sub_sitemaps(source_module, opts \\ []) do
    if function_exported?(source_module, :sub_sitemaps, 1) do
      source_module.sub_sitemaps(opts)
    else
      nil
    end
  end

  @doc """
  Returns the settings schema for a source module.

  Calls the optional `sitemap_settings_schema/0` callback if implemented,
  otherwise returns `[]` (no source-specific settings to render).
  """
  @spec get_settings_schema(module()) :: [settings_field()]
  def get_settings_schema(source_module) do
    if function_exported?(source_module, :sitemap_settings_schema, 0) do
      source_module.sitemap_settings_schema()
    else
      []
    end
  end

  @doc """
  Safely collects entries from a source, handling errors gracefully.

  A streaming source (`streaming?/1`) is never collected: this returns `[]`
  for it, so no list-based path (flat mode, the HTML sitemap, domain mode)
  materialises a stream. Read one with `safe_stream/2`.

  A source that raises or exits returns `[]` here, and is reported to the
  `:on_failure` callback in `opts` (`fun.(source_module, reason)`), which the
  generator uses to keep a build with a failed source from being published.
  """
  @spec safe_collect(module(), keyword()) :: [UrlEntry.t()]
  def safe_collect(source_module, opts \\ []) do
    force = Keyword.get(opts, :force, false)

    if valid_source?(source_module) and not streaming?(source_module) and
         (force or source_module.enabled?()) do
      source_module.collect(opts)
    else
      []
    end
  rescue
    error ->
      Logger.warning(
        "Sitemap source #{inspect(source_module)} failed to collect: #{inspect(error)}"
      )

      report_failure(opts, source_module, error)
      []
  catch
    :exit, reason ->
      Logger.warning(
        "Sitemap source #{inspect(source_module)} failed to collect: #{inspect(reason)}"
      )

      report_failure(opts, source_module, {:exit, reason})
      []
  end

  @doc """
  Re-raises `error` when it is a transient database failure (a timeout, a lost
  connection, a cancelled query); returns `:ok` otherwise.

  A source that rescues its own errors and returns `[]` calls this first in its
  `rescue`, so a database hiccup fails the build (and the previous sitemap keeps
  being served) instead of publishing the sitemap without that source's URLs.
  Other errors (an optional module that is not installed, a table that does not
  exist) are still the source's to swallow.
  """
  @spec reraise_transient(Exception.t(), Exception.stacktrace()) :: :ok
  def reraise_transient(error, stacktrace) do
    if transient_error?(error), do: reraise(error, stacktrace), else: :ok
  end

  @transient_codes ~w(query_canceled admin_shutdown crash_shutdown cannot_connect_now
                      too_many_connections lock_not_available deadlock_detected
                      serialization_failure connection_exception connection_failure)a

  @doc false
  @spec transient_error?(term()) :: boolean()
  def transient_error?(%DBConnection.ConnectionError{}), do: true
  def transient_error?(%Postgrex.Error{postgres: %{code: code}}), do: code in @transient_codes
  def transient_error?(_), do: false

  defp report_failure(opts, source_module, reason) do
    case Keyword.get(opts, :on_failure) do
      fun when is_function(fun, 2) -> fun.(source_module, reason)
      _ -> :ok
    end
  end

  @doc """
  The streaming counterpart of `safe_collect/2`.

  Returns `{:ok, enumerable}` for a valid, enabled (or `force: true`)
  streaming source, `:skip` for anything else (not a streaming source,
  disabled, or `stream/1` raised, exited or returned something that is not
  enumerable — those are logged).

  Unlike a list, a stream can still fail while it is being read, after part
  of it has been written out. The returned enumerable logs such a failure
  with the source's name and then raises `PhoenixKitSEO.Sitemap.Sources.Runner.StreamError`,
  so the consumer can drop what it wrote for this source (the generator
  does) instead of publishing a silently truncated sitemap. An `:exit` (a
  dead connection pool) is turned into the same exception.

  A failure before the stream exists (`stream/1` raised, exited or returned a
  non-enumerable) is reported to the `:on_failure` callback in `opts`, like
  `safe_collect/2` does.
  """
  @spec safe_stream(module(), keyword()) :: {:ok, Enumerable.t()} | :skip
  def safe_stream(source_module, opts \\ []) do
    force = Keyword.get(opts, :force, false)

    if valid_source?(source_module) and streaming?(source_module) and
         (force or source_module.enabled?()) do
      case source_module.stream(opts) do
        stream when is_list(stream) or is_struct(stream) or is_function(stream, 2) ->
          {:ok, guard_stream(stream, source_module)}

        other ->
          Logger.warning(
            "Sitemap source #{inspect(source_module)} stream/1 returned a non-enumerable: " <>
              inspect(other, limit: 5)
          )

          report_failure(opts, source_module, {:not_enumerable, other})
          :skip
      end
    else
      :skip
    end
  rescue
    error ->
      Logger.warning(
        "Sitemap source #{inspect(source_module)} failed to stream: #{inspect(error)}"
      )

      report_failure(opts, source_module, error)
      :skip
  catch
    :exit, reason ->
      Logger.warning(
        "Sitemap source #{inspect(source_module)} failed to stream: #{inspect(reason)}"
      )

      report_failure(opts, source_module, {:exit, reason})
      :skip
  end

  @doc """
  The repo a streaming source is enumerated in a transaction of, or `nil`.

  `stream_repo/0` when the source implements it, otherwise the repo
  PhoenixKit is configured with (`nil` when there is none).
  """
  @spec stream_repo(module()) :: module() | nil
  def stream_repo(source_module) do
    if function_exported?(source_module, :stream_repo, 0) do
      source_module.stream_repo()
    else
      PhoenixKit.Config.get(:repo, nil)
    end
  end

  # Wraps every pull of the source's enumerable so a failure mid-way is
  # logged once, with the source's name, and surfaces as one exception type.
  # Suspended continuations are wrapped too, so a consumer that suspends
  # (zip, take) stays guarded on every resume.
  defp guard_stream(enumerable, source_module) do
    fn acc, fun ->
      guarded(&Enumerable.reduce(enumerable, &1, fun), source_module).(acc)
    end
  end

  defp guarded(reduce, source_module) do
    fn acc ->
      try do
        case reduce.(acc) do
          {:suspended, acc, continuation} ->
            {:suspended, acc, guarded(continuation, source_module)}

          other ->
            other
        end
      rescue
        error in __MODULE__.StreamError ->
          reraise error, __STACKTRACE__

        error ->
          raise_stream_error(source_module, error)
      catch
        :exit, reason ->
          raise_stream_error(source_module, {:exit, reason})
      end
    end
  end

  defp raise_stream_error(source_module, reason) do
    Logger.warning(
      "Sitemap source #{inspect(source_module)} failed while streaming: #{inspect(reason)}"
    )

    raise __MODULE__.StreamError, source: source_module, reason: reason
  end

  defmodule StreamError do
    @moduledoc """
    Raised by the enumerable `PhoenixKit.Modules.Sitemap.Sources.Source.safe_stream/2`
    returns when the source's stream fails while being read.
    """
    defexception [:source, :reason]

    @impl true
    def message(%{source: source, reason: reason}) do
      "sitemap source #{inspect(source)} failed while streaming: #{inspect(reason)}"
    end
  end
end
