defmodule Spacestead.Fixtures do
  alias Spacestead.Accounts

  def admin_attrs(attrs \\ %{}) do
    Map.merge(
      %{
        "display_name" => "Andrew",
        "email" => "admin@example.com",
        "password" => "correct horse battery staple",
        "space_name" => "Home"
      },
      attrs
    )
  end

  def setup_admin!(attrs \\ %{}) do
    {:ok, result} = Accounts.setup_admin(admin_attrs(attrs))
    result
  end

  def invite_member!(admin, attrs \\ %{}) do
    {:ok, invite, token} = Accounts.create_invite(admin, %{"email" => "member@example.com"})

    {:ok, result} =
      Accounts.register_with_invite(
        token,
        Map.merge(
          %{
            "display_name" => "Member",
            "email" => "member@example.com",
            "password" => "another correct password",
            "space_name" => "Member space"
          },
          attrs
        )
      )

    Map.put(result, :invite, invite)
  end
end
