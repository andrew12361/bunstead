defmodule Spacestead.Thumbnails do
  @moduledoc """
  Tile pictures for apps: an actual screenshot of the app, never an
  icon or gradient.

  Resolution order for an app:
  1. `<data>/apps/<id>/preview.jpg` (or .png) — a captured screenshot
     dropped there by a future screenshot-on-deploy step wins.
  2. The bundled preview screenshot of the template the current
     version was deployed from (manifest `"template"`).
  3. nil — the card falls back to its initial-letter tile.
  """

  alias Spacestead.Registry.App
  alias Spacestead.Runtime
  alias Spacestead.Runtime.Paths
  alias Spacestead.Workspace.Templates

  @doc "JPEG/PNG bytes for an app tile, or nil. Returns {bytes, content_type}."
  def for_app(%App{} = app) do
    captured(app.id) || template_preview(app)
  end

  defp captured(app_id) do
    Enum.find_value(
      [{"preview.jpg", "image/jpeg"}, {"preview.png", "image/png"}],
      fn {name, type} ->
        path = Path.join(Paths.app_dir(app_id), name)

        case File.read(path) do
          {:ok, bytes} when byte_size(bytes) > 0 -> {bytes, type}
          _ -> nil
        end
      end
    )
  end

  defp template_preview(app) do
    with %{} = version <- Runtime.current_version(app),
         %{"template" => template_id} <- version.manifest,
         bytes when is_binary(bytes) <- Templates.preview_bytes(template_id) do
      {bytes, "image/jpeg"}
    else
      _ -> nil
    end
  end
end
