defmodule Spacestead.Slug do
  @moduledoc false
  import Ecto.Changeset

  @format ~r/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/

  def validate_slug(changeset, field \\ :slug) do
    changeset
    |> update_change(field, &normalize/1)
    |> validate_required([field])
    |> validate_length(field, min: 2, max: 64)
    |> validate_format(field, @format,
      message: "must use lowercase letters, numbers, and single hyphens"
    )
  end

  def normalize(nil), do: nil
  def normalize(value), do: value |> String.trim() |> String.downcase()

  def from_name(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> case do
      "" -> "space"
      slug -> String.slice(slug, 0, 64) |> String.trim_trailing("-")
    end
  end
end
