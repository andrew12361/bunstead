defmodule Spacestead.SpacesRegistryTest do
  use Spacestead.DataCase

  alias Spacestead.{Fixtures, Registry, Spaces}

  test "users cannot access another user's spaces or apps" do
    %{user: admin, space: admin_space} = Fixtures.setup_admin!()
    %{user: member, space: member_space} = Fixtures.invite_member!(admin)

    {:ok, app} =
      Registry.create_app(admin, admin_space.id, %{
        "name" => "Weather",
        "description" => "Forecast"
      })

    assert Spaces.get_owned_space(member, admin_space.id) == nil

    assert {:error, :not_found} =
             Spaces.update_space(member, admin_space.id, %{"name" => "Hacked"})

    assert {:error, :not_found} = Spaces.delete_space(member, admin_space.id)
    assert Registry.get_owned_app(member, admin_space.id, app.id) == nil
    assert {:error, :not_found} = Registry.create_app(member, admin_space.id, %{"name" => "Nope"})

    assert {:error, :not_found} =
             Registry.update_app(member, admin_space.id, app.id, %{"name" => "Nope"})

    assert {:error, :not_found} = Registry.delete_app(member, admin_space.id, app.id)
    assert Spaces.get_owned_space(member, member_space.id).id == member_space.id
  end

  test "space and app slugs are normalized, validated, and unique in scope" do
    %{user: admin, space: space} = Fixtures.setup_admin!()

    assert {:error, changeset} =
             Spaces.create_space(admin, %{"name" => "Other", "slug" => "HOME"})

    assert "has already been taken" in errors_on(changeset).slug

    assert {:error, changeset} =
             Spaces.create_space(admin, %{"name" => "Bad", "slug" => "bad_slug!"})

    assert errors_on(changeset).slug

    {:ok, app} = Registry.create_app(admin, space.id, %{"name" => "My App!"})
    assert app.slug == "my-app"
    assert app.status == :draft
    assert app.current_version == nil

    assert {:error, changeset} =
             Registry.create_app(admin, space.id, %{"name" => "Again", "slug" => "my-app"})

    assert "has already been taken" in errors_on(changeset).slug
  end

  test "app registry CRUD" do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(admin, space.id, %{"name" => "Tasks"})

    {:ok, app} =
      Registry.update_app(admin, space.id, app.id, %{
        "status" => "ready",
        "current_version" => "v1"
      })

    assert app.status == :ready
    assert app.current_version == "v1"
    assert [%{id: id}] = Registry.list_apps(space)
    assert id == app.id
    assert {:ok, _} = Registry.delete_app(admin, space.id, app.id)
    assert Registry.list_apps(space) == []
  end
end
