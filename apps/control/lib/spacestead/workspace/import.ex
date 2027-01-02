defmodule Spacestead.Workspace.Import do
  @moduledoc """
  Import an app from a ZIP upload, plus the bundled-template gallery.

  ZIP rules (validated from the central directory before anything is
  extracted to memory, so a zip bomb is rejected on declared sizes):

  - archive ≤ #{5 * 1024 * 1024} bytes, ≤ 100 entries
  - no absolute paths, `..` traversal, backslashes, or symlink entries
  - a single wrapper directory (`my-app/client/...`) is stripped
  - Spacestead's own export format round-trips: `source/` is stripped
    and `spacestead-export.json`, `app.db` (data is NOT restored on
    import — source only), `.gitignore`, `bun.lock`, `node_modules/`,
    `dist/` and `.git/` entries are skipped without being extracted
  - every remaining file must pass the builder source allowlist
    (`GeneratedFiles.validate_file_list/1`: paths, per-file/total size
    caps, forbidden APIs, dependency allowlist); `__MACOSX/` and
    `.DS_Store` metadata is ignored, anything else disallowed rejects
    the whole import with the offending paths listed
  - `client/index.html` and `server/actions.ts` are required

  The imported files are layered over the bundled template (so SDK
  wiring, tsconfig, etc. exist even if the ZIP omits them) and built
  through the normal version pipeline. If the build fails the app and
  failed version remain, fixable from the Code tab.
  """

  alias Spacestead.Builder.GeneratedFiles
  alias Spacestead.{Registry, Runtime, Spaces}
  alias Spacestead.Runtime.Paths

  @max_zip_bytes 5 * 1024 * 1024
  @max_entries 100
  @required ~w(client/index.html server/actions.ts)

  def max_zip_bytes, do: @max_zip_bytes

  @doc """
  Validate + import. Returns `{:ok, app, version}` (version may be
  `:failed` if the build/gates failed — check `version.status`),
  `{:error, :not_found}`, `{:error, message}`, or
  `{:error, changeset}` for a bad app name/slug.
  """
  def import_zip(user, space_id, name, zip_path) do
    with {:ok, files} <- read_zip(zip_path),
         {:ok, app} <- Registry.create_app(user, space_id, %{"name" => name}) do
      case Runtime.create_generated_version(app, files,
             summary: "Imported from ZIP (#{length(files)} files)",
             manifest: %{"origin" => "zip_import", "imported_files" => Enum.map(files, & &1.path)}
           ) do
        {:ok, app, version} -> {:ok, app, version}
        {:error, version} -> {:ok, app, version}
      end
    end
  end

  @doc "Validate a ZIP and return `{:ok, [%{path, content}]}` without importing."
  def read_zip(zip_path) when is_binary(zip_path) do
    with {:ok, %{size: size}} <- File.stat(zip_path),
         :ok <- check(size <= @max_zip_bytes, "ZIP is too large (max #{@max_zip_bytes} bytes)"),
         {:ok, entries} <- list_entries(zip_path),
         :ok <-
           check(length(entries) <= @max_entries, "Too many entries in ZIP (max #{@max_entries})"),
         :ok <- validate_entries(entries),
         {:ok, extracted} <- unzip(zip_path, entries) do
      files =
        extracted
        |> Enum.map(fn {name, content} -> %{path: to_string(name), content: content} end)
        |> Enum.reject(&skippable?(&1.path))
        |> normalize_paths()

      with :ok <- validate_files(files) do
        {:ok, files}
      end
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> {:error, "Could not read that ZIP file"}
    end
  end

  defp check(true, _), do: :ok
  defp check(false, message), do: {:error, message}

  defp list_entries(zip_path) do
    case :zip.list_dir(String.to_charlist(zip_path)) do
      {:ok, entries} ->
        {:ok,
         Enum.flat_map(entries, fn
           {:zip_file, name, info, _comment, _offset, _comp_size} ->
             [
               %{
                 name: to_string(name),
                 size: elem(info, 1),
                 type: elem(info, 2),
                 mode: elem(info, 7)
               }
             ]

           _ ->
             []
         end)}

      {:error, _} ->
        {:error, "That file is not a readable ZIP archive"}
    end
  end

  defp validate_entries(entries) do
    limits = GeneratedFiles.limits()
    # Skipped entries (export manifest, app.db, bun.lock, ...) are
    # never extracted, so their declared sizes don't count against
    # the source caps — an exported app.db may legitimately be large.
    kept = Enum.reject(entries, &skippable?(&1.name))

    cond do
      Enum.any?(entries, &unsafe_name?(&1.name)) ->
        bad = Enum.find(entries, &unsafe_name?(&1.name))
        {:error, "Unsafe path in ZIP: #{bad.name}"}

      Enum.any?(entries, &symlink?/1) ->
        {:error, "ZIP contains a symlink entry, which is not allowed"}

      Enum.any?(kept, &(&1.size > limits.max_file_bytes)) ->
        {:error, "A file in the ZIP exceeds #{limits.max_file_bytes} bytes"}

      Enum.sum(Enum.map(kept, & &1.size)) > limits.max_total_bytes * 2 ->
        {:error, "ZIP contents are too large uncompressed"}

      true ->
        :ok
    end
  end

  defp unsafe_name?(name) do
    String.starts_with?(name, ["/", "\\"]) or String.contains?(name, ["\\", ".."]) or
      Regex.match?(~r/^[A-Za-z]:/, name)
  end

  # Unix symlink: file-type bits 0o120000 in the stored mode.
  defp symlink?(%{mode: mode}) when is_integer(mode),
    do: Bitwise.band(mode, 0o170000) == 0o120000

  defp symlink?(_), do: false

  defp metadata?(path),
    do: String.starts_with?(path, "__MACOSX/") or Path.basename(path) == ".DS_Store"

  # Entries that are part of an export / a working tree but are not
  # app source: skipped (and never extracted) rather than rejected.
  @skip_basenames ~w(spacestead-export.json app.db app.db-wal app.db-shm .gitignore bun.lock)
  @skip_segments ~w(node_modules dist .git)

  defp skippable?(path) do
    String.ends_with?(path, "/") or metadata?(path) or Path.basename(path) in @skip_basenames or
      Enum.any?(String.split(path, "/"), &(&1 in @skip_segments))
  end

  # Extract only the entries that will actually be imported, so a
  # large app.db in an export archive is never loaded into memory.
  defp unzip(zip_path, entries) do
    wanted =
      entries
      |> Enum.reject(&skippable?(&1.name))
      |> Enum.map(&String.to_charlist(&1.name))

    case :zip.unzip(String.to_charlist(zip_path), [{:file_list, wanted}, :memory]) do
      {:ok, files} -> {:ok, files}
      {:error, _} -> {:error, "Could not extract that ZIP archive"}
    end
  end

  # Export archives nest source under `source/`; plain archives may
  # have one wrapper directory. Handle both (including a wrapper
  # around an export), then re-check skippables after stripping.
  defp normalize_paths(files) do
    files
    |> strip_source_prefix()
    |> strip_wrapper()
    |> strip_source_prefix()
    |> Enum.reject(&skippable?(&1.path))
  end

  defp strip_source_prefix(files) do
    if Enum.any?(files, &String.starts_with?(&1.path, "source/")) do
      Enum.map(files, fn f ->
        %{f | path: String.replace_prefix(f.path, "source/", "")}
      end)
    else
      files
    end
  end

  # `my-app/client/...` -> `client/...` when every file shares one
  # top-level directory and no allowlisted root sits at the top.
  defp strip_wrapper(files) do
    paths = Enum.map(files, & &1.path)

    roots = ~w(client server package.json README.md tsconfig.json)

    if Enum.any?(paths, fn p -> hd(String.split(p, "/")) in roots end) do
      files
    else
      case paths |> Enum.map(&hd(String.split(&1, "/"))) |> Enum.uniq() do
        [wrapper] ->
          Enum.map(files, fn f ->
            %{f | path: String.replace_prefix(f.path, wrapper <> "/", "")}
          end)

        _ ->
          files
      end
    end
  end

  defp validate_files(files) do
    disallowed = Enum.reject(files, &GeneratedFiles.valid_path?(&1.path))

    cond do
      files == [] ->
        {:error, "ZIP contains no app files"}

      disallowed != [] ->
        {:error,
         "Files outside the app-source allowlist: " <>
           Enum.map_join(Enum.take(disallowed, 10), ", ", & &1.path) <>
           " (allowed: client/, server/, package.json, README.md, tsconfig.json)"}

      true ->
        missing = @required -- Enum.map(files, & &1.path)

        if missing != [] do
          {:error, "ZIP is missing required file(s): #{Enum.join(missing, ", ")}"}
        else
          GeneratedFiles.validate_file_list(files)
        end
    end
  end

  # --- template gallery ---

  alias Spacestead.Workspace.Templates

  @doc "Bundled templates available to deploy (5 defaults + hello starter)."
  def templates, do: Templates.list()

  @doc """
  Create an app in an owned space from a bundled template and deploy
  it. Templates may declare a seed schedule (habit tracker daily
  rollover); it is created after a successful deploy, best-effort.
  """
  def deploy_template(user, space_id, template_id, name) do
    template = Templates.get(template_id)

    cond do
      is_nil(Spaces.get_owned_space(user, space_id)) ->
        {:error, :not_found}

      is_nil(template) or not File.dir?(Paths.template_dir(template_id)) ->
        {:error, "Unknown or unavailable template: #{template_id}"}

      true ->
        attrs = %{"name" => name, "description" => template.description}

        with {:ok, app} <- Registry.create_app(user, space_id, attrs) do
          case Runtime.deploy_template(app, template_id) do
            {:ok, app, version} ->
              seed_schedule(user, space_id, app, template)
              {:ok, app, version}

            {:error, version} ->
              {:ok, app, version}
          end
        end
    end
  end

  defp seed_schedule(_user, _space_id, _app, %{schedule: nil}), do: :ok

  defp seed_schedule(user, space_id, app, %{schedule: attrs}) do
    case Spacestead.Scheduling.create_schedule(user, space_id, app.id, attrs) do
      {:ok, _schedule} -> :ok
      {:error, _} -> :ok
    end
  rescue
    _ -> :ok
  end
end
