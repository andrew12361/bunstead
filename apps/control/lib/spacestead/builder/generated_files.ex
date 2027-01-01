defmodule Spacestead.Builder.GeneratedFiles do
  @moduledoc """
  Strict validation of model-returned file operations. The model returns
  JSON {summary, files: [{path, content}], notes}; anything outside the
  app-source allowlist is rejected before a single byte is staged.
  """

  @max_files 30
  @max_file_bytes 100_000
  @max_total_bytes 500_000
  # @bunstead/app-sdk is the pre-rename name; existing app sources may
  # still import it, and the image ships a compatibility alias.
  @allowed_deps ~w(react react-dom zod @spacestead/app-sdk @bunstead/app-sdk)
  @allowed_dev_deps ~w(@types/bun @types/react @types/react-dom typescript)
  @forbidden [
    {~r/from\s+["'](node:)?fs["']|require\(["'](node:)?fs["']\)/, "filesystem access"},
    {~r/child_process/, "child_process"},
    {~r/Bun\.spawn|spawnSync/, "process spawning"},
    {~r/process\.env/, "process.env"},
    {~r/\beval\s*\(/, "eval"},
    {~r/new\s+Function\s*\(/, "Function constructor"}
  ]

  def parse_and_validate(text) when is_binary(text) do
    json = extract_json(text)

    with {:ok, payload} <- Jason.decode(json),
         :ok <- validate_payload(payload) do
      {:ok,
       %{
         summary: payload["summary"] |> to_string() |> String.slice(0, 2000),
         notes: payload["notes"] && String.slice(to_string(payload["notes"]), 0, 2000),
         files:
           Enum.map(payload["files"], fn f ->
             %{path: f["path"], content: f["content"]}
           end)
       }}
    else
      {:error, %Jason.DecodeError{}} -> {:error, "Model did not return valid JSON"}
      {:error, message} -> {:error, message}
    end
  end

  # Models sometimes wrap JSON in code fences despite instructions.
  defp extract_json(text) do
    text = String.trim(text)

    cond do
      String.starts_with?(text, "```") ->
        text
        |> String.replace(~r/\A```(?:json)?\s*/, "")
        |> String.replace(~r/\s*```\z/, "")

      true ->
        case :binary.match(text, "{") do
          {start, _} -> binary_part(text, start, byte_size(text) - start)
          :nomatch -> text
        end
    end
  end

  defp validate_payload(%{"summary" => summary, "files" => files})
       when is_binary(summary) and is_list(files) do
    cond do
      files == [] -> {:error, "Model returned no files"}
      length(files) > @max_files -> {:error, "Too many files (max #{@max_files})"}
      true -> validate_files(files)
    end
  end

  defp validate_payload(_), do: {:error, "Model JSON must contain summary and files"}

  defp validate_files(files) do
    paths = Enum.map(files, & &1["path"])

    cond do
      length(Enum.uniq(paths)) != length(paths) ->
        {:error, "Duplicate file paths in model output"}

      Enum.sum(Enum.map(files, &byte_size(to_string(&1["content"])))) > @max_total_bytes ->
        {:error, "Generated files exceed #{@max_total_bytes} bytes total"}

      true ->
        Enum.reduce_while(files, :ok, fn file, :ok ->
          case validate_file(file) do
            :ok -> {:cont, :ok}
            error -> {:halt, error}
          end
        end)
    end
  end

  defp validate_file(%{"path" => path, "content" => content})
       when is_binary(path) and is_binary(content) do
    cond do
      byte_size(content) > @max_file_bytes ->
        {:error, "#{path} exceeds #{@max_file_bytes} bytes"}

      not valid_path?(path) ->
        {:error, "Path not allowed: #{path}"}

      path == "package.json" ->
        validate_package_json(content)

      true ->
        check_forbidden(path, content)
    end
  end

  defp validate_file(_), do: {:error, "Each file needs string path and content"}

  defp valid_path?(path) do
    not String.contains?(path, ["\\", "..", "//"]) and
      not String.starts_with?(path, ["/", "."]) and
      (path in ["package.json", "README.md", "tsconfig.json"] or
         (String.starts_with?(path, ["client/", "server/"]) and
            Path.extname(path) in [".ts", ".tsx", ".css", ".html", ".json", ".md"] and
            not String.contains?(path, ["node_modules", "/dist/", "/."])))
  end

  defp check_forbidden(path, content) do
    case Enum.find(@forbidden, fn {regex, _} -> Regex.match?(regex, content) end) do
      {_, label} -> {:error, "#{path} uses forbidden #{label}"}
      nil -> :ok
    end
  end

  defp validate_package_json(content) do
    case Jason.decode(content) do
      {:ok, pkg} ->
        deps = Map.keys(pkg["dependencies"] || %{})
        dev = Map.keys(pkg["devDependencies"] || %{})

        cond do
          deps -- @allowed_deps != [] ->
            {:error, "Dependencies not allowlisted: #{Enum.join(deps -- @allowed_deps, ", ")}"}

          dev -- @allowed_dev_deps != [] ->
            {:error,
             "Dev dependencies not allowlisted: #{Enum.join(dev -- @allowed_dev_deps, ", ")}"}

          pkg["scripts"] not in [nil, %{}] and
              Map.keys(pkg["scripts"]) -- ["build", "test", "typecheck"] != [] ->
            {:error, "package.json scripts may not add new commands"}

          true ->
            :ok
        end

      _ ->
        {:error, "package.json is not valid JSON"}
    end
  end
end
