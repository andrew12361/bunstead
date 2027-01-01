defmodule Spacestead.FakeScheduleInvoker do
  @moduledoc """
  Test invoker for scheduled/manual action runs. Result is controlled
  via `Application.put_env(:spacestead, :fake_invoker_result, ...)`
  (`{:ok, output}` or `{:error, message}`; default success). When
  `:fake_invoker_pid` is set, each invocation is reported to it as
  `{:fake_invoked, app_id, action_name, args}`.
  """

  def invoke(app, action_name, args, _opts \\ []) do
    if pid = Application.get_env(:spacestead, :fake_invoker_pid) do
      send(pid, {:fake_invoked, app.id, action_name, args})
    end

    Application.get_env(:spacestead, :fake_invoker_result, {:ok, %{"ok" => true}})
  end
end
