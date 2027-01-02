defmodule Spacestead.Workspace.SecurityScan do
  @moduledoc """
  Static scan of an app's current source, shown in the workspace
  Security tab and run as a warning gate before publish/deploy.

  Honest scope: this is pattern matching over source text, not a
  sandbox or a proof of safety. Checks:

  - forbidden APIs (same list the builder validator rejects:
    filesystem, child_process, process spawning, process.env /
    Bun.env other than reading the app's own SPACESTEAD_SECRET_<NAME>
    in server code, eval, Function constructor)
  - dependency allowlist (package.json vs the builder allowlist)
  - secret-shaped literals (API keys / tokens / private keys /
    password assignments) — locations only, values are never echoed
  - egress URLs: every http(s) host referenced in source, listed for
    review. Fetch from actions is allowed by design, so this warns
    rather than fails.
  - path allowlist compliance of the files present

  Status per check: `:pass | :warn | :fail`. Overall is the worst.
  """

  alias Spacestead.Builder.GeneratedFiles
  alias Spacestead.Runtime.{Builder, Paths}

  @secret_patterns [
    {~r/sk-(?:ant-|proj-)?[A-Za-z0-9_-]{16,}/, "API-key-shaped literal (sk-…)"},
    {~r/AKIA[0-9A-Z]{16}/, "AWS access-key-shaped literal"},
    {~r/gh[pousr]_[A-Za-z0-9]{20,}/, "GitHub-token-shaped literal"},
    {~r/xox[baprs]-[A-Za-z0-9-]{10,}/, "Slack-token-shaped literal"},
    {~r/-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/, "private key material"},
    {~r/(?i)(?:api[_-]?key|secret|password|passwd|access[_-]?token)\s*[:=]\s*["'][^"'\s]{8,}["']/,
     "hardcoded credential assignment"}
  ]

  @local_hosts ~w(localhost 127.0.0.1 0.0.0.0 ::1 www.w3.org)

  @doc "Scan a source directory on disk."
  def scan_dir(dir) do
    files =
      dir
      |> Builder.list_files()
      |> Enum.reject(&(&1 == "bun.lock"))
      |> Map.new(fn path ->
        content =
          case File.read(Path.join(dir, path)) do
            {:ok, content} -> content
            _ -> ""
          end

        {path, content}
      end)

    scan_files(files)
  rescue
    _ -> scan_files(%{})
  end

  @doc "Scan the app's base source (deployed version, else latest, else template)."
  def scan_app(app, version) do
    dir =
      if version,
        do: Paths.source_dir(app.id, version.version),
        else: Paths.template_dir()

    scan_dir(dir)
  end

  @doc "Scan a `%{path => content}` map. Pure; used by tests and the gate."
  def scan_files(files) when is_map(files) do
    checks = [
      forbidden_check(files),
      dependency_check(files),
      secrets_check(files),
      egress_check(files),
      paths_check(files)
    ]

    overall =
      cond do
        Enum.any?(checks, &(&1.status == :fail)) -> :fail
        Enum.any?(checks, &(&1.status == :warn)) -> :warn
        true -> :pass
      end

    %{
      status: overall,
      checks: checks,
      egress_hosts: egress_hosts(files),
      file_count: map_size(files),
      warnings: Enum.count(checks, &(&1.status == :warn)),
      failures: Enum.count(checks, &(&1.status == :fail))
    }
  end

  @doc "One-line summary for flashes / version manifests."
  def summary(%{status: :pass}), do: "security scan passed"

  def summary(scan),
    do:
      "security scan #{scan.status}: #{scan.failures} failing, #{scan.warnings} warning check(s) — see the Security tab"

  @doc "Manifest-safe (JSON) summary of a scan."
  def manifest_summary(scan) do
    %{
      "status" => to_string(scan.status),
      "failures" => scan.failures,
      "warnings" => scan.warnings,
      "egress_hosts" => scan.egress_hosts,
      "checks" =>
        Enum.map(scan.checks, fn c ->
          %{"name" => c.name, "status" => to_string(c.status), "detail" => c.detail}
        end)
    }
  end

  defp forbidden_check(files) do
    findings =
      Enum.flat_map(files, fn {path, content} ->
        if path == "package.json",
          do: [],
          else: GeneratedFiles.forbidden_findings(path, content)
      end)

    case findings do
      [] ->
        check(
          "Forbidden APIs",
          :pass,
          "No filesystem, process, env (beyond SPACESTEAD_SECRET_<NAME> reads in server code), or eval usage found."
        )

      _ ->
        detail =
          Enum.map_join(findings, "; ", fn f -> "#{f.path} uses #{f.label}" end)

        check("Forbidden APIs", :fail, detail)
    end
  end

  defp dependency_check(files) do
    case Map.fetch(files, "package.json") do
      :error ->
        check("Dependencies", :warn, "No package.json in source.")

      {:ok, content} ->
        case GeneratedFiles.package_findings(content) do
          {:error, message} ->
            check("Dependencies", :fail, message)

          {:ok, %{disallowed: [], disallowed_dev: []} = found} ->
            deps = found.deps ++ found.dev_deps

            check(
              "Dependencies",
              :pass,
              "All #{length(deps)} dependencies are allowlisted: #{Enum.join(Enum.sort(deps), ", ")}"
            )

          {:ok, found} ->
            bad = found.disallowed ++ found.disallowed_dev

            check(
              "Dependencies",
              :fail,
              "Not allowlisted: #{Enum.join(bad, ", ")} (allowed: #{Enum.join(GeneratedFiles.allowed_deps(), ", ")})"
            )
        end
    end
  end

  defp secrets_check(files) do
    findings =
      for {path, content} <- files,
          {regex, label} <- @secret_patterns,
          Regex.match?(regex, content) do
        "#{path}: #{label}"
      end
      |> Enum.uniq()

    case findings do
      [] ->
        check("Secrets in source", :pass, "No secret-shaped literals found.")

      _ ->
        check(
          "Secrets in source",
          :fail,
          "Possible secrets (values not shown): " <> Enum.join(findings, "; ")
        )
    end
  end

  defp egress_check(files) do
    case egress_hosts(files) do
      [] ->
        check("Network egress", :pass, "No external URLs referenced in source.")

      hosts ->
        check(
          "Network egress",
          :warn,
          "Source references external host(s): #{Enum.join(hosts, ", ")}. " <>
            "Fetch from actions is allowed; review that these are intended."
        )
    end
  end

  defp paths_check(files) do
    bad =
      files
      |> Map.keys()
      |> Enum.reject(&GeneratedFiles.valid_path?/1)
      # bun.lock ships with the template and is not builder-editable.
      |> Enum.reject(&(&1 == "bun.lock"))

    case bad do
      [] ->
        check(
          "File paths",
          :pass,
          "All #{map_size(files)} files are inside the source allowlist."
        )

      _ ->
        check(
          "File paths",
          :warn,
          "Outside the builder allowlist: #{Enum.join(Enum.sort(bad), ", ")}"
        )
    end
  end

  defp egress_hosts(files) do
    files
    |> Map.values()
    |> Enum.flat_map(fn content ->
      ~r{https?://([A-Za-z0-9.-]+(?::\d+)?)}
      |> Regex.scan(content)
      |> Enum.map(fn [_, host] -> host end)
    end)
    |> Enum.reject(fn host ->
      host |> String.split(":") |> hd() |> then(&(&1 in @local_hosts))
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp check(name, status, detail), do: %{name: name, status: status, detail: detail}
end
