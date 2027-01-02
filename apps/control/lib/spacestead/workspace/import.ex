defmodule Spacestead.Workspace.Import do
  @moduledoc """
  Import an app from a ZIP upload, plus the bundled-template gallery.

  ZIP rules (validated from the central directory before anything is
  extracted to memory, so a zip bomb is rejected on declared sizes):

  - archive ≤ #{5 * 1024 * 1024} bytes, ≤ 100 entries
  - no absolute paths, `..` traversal, backslashes, or symlink entries
  - a single wrapper directory (`my-app/client/...`) is stripped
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
         {:ok, extracted} <- unzip(zip_path) do
      files =
        extracted
        |> Enum.map(fn {name, content} -> %{path: to_string(name), content: content} end)
        |> Enum.reject(&metadata?(&1.path))
        |> strip_wrapper()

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

    cond do
      Enum.any?(entries, &unsafe_name?(&1.name)) ->
        bad = Enum.find(entries, &unsafe_name?(&1.name))
        {:error, "Unsafe path in ZIP: #{bad.name}"}

      Enum.any?(entries, &symlink?/1) ->
        {:error, "ZIP contains a symlink entry, which is not allowed"}

      Enum.any?(entries, &(&1.size > limits.max_file_bytes and not metadata?(&1.name))) ->
        {:error, "A file in the ZIP exceeds #{limits.max_file_bytes} bytes"}

      Enum.sum(Enum.map(entries, & &1.size)) > limits.max_total_bytes * 2 ->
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

  defp unzip(zip_path) do
    case :zip.unzip(String.to_charlist(zip_path), [:memory]) do
      {:ok, files} -> {:ok, files}
      {:error, _} -> {:error, "Could not extract that ZIP archive"}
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

  @doc "Bundled templates available to deploy (currently the hello dashboard)."
  def templates do
    dir = Paths.template_dir()

    [
      %{
        id: "hello-dashboard",
        name: "Hello Dashboard",
        description:
          "Starter dashboard with a counter action, SQLite persistence, and the full React + TypeScript app contract. The same template new apps deploy.",
        path: dir,
        available: File.dir?(dir),
        files:
          if(File.dir?(dir),
            do: Spacestead.Runtime.Builder.list_files(dir) |> Enum.sort(),
            else: []
          )
      }
    ]
  end

  @doc "Create an app in an owned space from a bundled template and deploy it."
  def deploy_template(user, space_id, template_id, name) do
    cond do
      is_nil(Spaces.get_owned_space(user, space_id)) ->
        {:error, :not_found}

      not Enum.any?(templates(), &(&1.id == template_id and &1.available)) ->
        {:error, "Unknown or unavailable template: #{template_id}"}

      true ->
        with {:ok, app} <- Registry.create_app(user, space_id, %{"name" => name}) do
          case Runtime.deploy_template(app) do
            {:ok, app, version} -> {:ok, app, version}
            {:error, version} -> {:ok, app, version}
          end
        end
    end
  end
end
