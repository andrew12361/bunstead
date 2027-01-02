defmodule Spacestead.Workspace do
  @moduledoc """
  App-workspace operations beyond the AI builder: hand-editing source
  files into a new version (same validation + build/deploy pipeline as
  generated code), so manual and AI changes share one history.
  """

  alias Spacestead.Builder.{Diff, GeneratedFiles, Prompt}
  alias Spacestead.Runtime
  alias Spacestead.Workspace.SecurityScan

  @doc """
  Save one hand-edited file as a new deployed version.

  The path/content go through the exact builder allowlist
  (`GeneratedFiles.validate_file_list/1`: path allowlist, size caps,
  forbidden APIs, dependency allowlist). On validation failure nothing
  is staged; on build/gate failure the version is marked failed and the
  previously deployed version keeps serving.

  Returns `{:ok, app, version, diff, scan}` |
  `{:error, :validation, message}` | `{:error, :build, version}`.
  """
  def save_code_file(app, path, content, summary \\ nil) do
    path = path |> to_string() |> String.trim()
    content = to_string(content)
    files = [%{path: path, content: content}]

    case GeneratedFiles.validate_file_list(files) do
      {:error, message} ->
        {:error, :validation, message}

      :ok ->
        base = Runtime.base_version(app)
        diff = Diff.compute(Prompt.base_files(app, base), files)

        summary =
          case summary |> to_string() |> String.trim() do
            "" -> "Manual edit: #{path} (#{diff.summary})"
            text -> String.slice(text, 0, 500)
          end

        case Runtime.create_generated_version(app, files,
               base_version: base,
               summary: summary,
               manifest: %{
                 "origin" => "manual_edit",
                 "edited_file" => path,
                 "diff_summary" => diff.summary,
                 "diff" => diff.diff
               }
             ) do
          {:ok, app, version} ->
            scan = SecurityScan.scan_app(app, version)
            {:ok, app, version, diff, scan}

          {:error, version} ->
            {:error, :build, version}
        end
    end
  end
end
