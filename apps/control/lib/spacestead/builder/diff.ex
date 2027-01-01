defmodule Spacestead.Builder.Diff do
  @moduledoc "Per-run file diff summary + capped unified diff (LCS via List.myers_difference)."

  @max_diff_chars 60_000

  @doc "base: %{path => content}; files: [%{path, content}]"
  def compute(base, files) do
    entries =
      Enum.flat_map(files, fn %{path: path, content: content} ->
        old = Map.get(base, path)

        cond do
          old == content ->
            []

          is_nil(old) ->
            [{path, :added, lines(content), 0, content, nil}]

          true ->
            [{path, :changed, count(content, old, :ins), count(content, old, :del), content, old}]
        end
      end)

    summary =
      case entries do
        [] ->
          "No file changes"

        _ ->
          Enum.map_join(entries, "; ", fn {path, kind, added, removed, _, _} ->
            "#{path} (#{kind} +#{added} -#{removed})"
          end)
      end

    diff =
      entries
      |> Enum.map_join("\n", fn {path, kind, _, _, content, old} ->
        header = "--- #{if kind == :added, do: "/dev/null", else: "a/" <> path}\n+++ b/#{path}"

        body =
          if kind == :added do
            content |> String.split("\n") |> Enum.map_join("\n", &("+" <> &1))
          else
            unified(old, content)
          end

        header <> "\n" <> body
      end)
      |> String.slice(0, @max_diff_chars)

    %{summary: summary, diff: diff, files_changed: length(entries)}
  end

  defp lines(content), do: content |> String.split("\n") |> length()

  defp count(new, old, kind) do
    old
    |> String.split("\n")
    |> List.myers_difference(String.split(new, "\n"))
    |> Keyword.get_values(kind)
    |> Enum.map(&length/1)
    |> Enum.sum()
  end

  defp unified(old, new) do
    old
    |> String.split("\n")
    |> List.myers_difference(String.split(new, "\n"))
    |> Enum.flat_map(fn
      {:eq, lines} -> Enum.map(lines, &(" " <> &1))
      {:del, lines} -> Enum.map(lines, &("-" <> &1))
      {:ins, lines} -> Enum.map(lines, &("+" <> &1))
    end)
    |> Enum.join("\n")
  end
end
