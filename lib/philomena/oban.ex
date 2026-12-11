defmodule Philomena.Oban do
  @moduledoc """
  Small Oban application wrapper to automatically recover jobs belonging to a
  worker with the same node name on worker startup.
  """

  import Ecto.Query
  require Logger

  @doc false
  @spec child_spec([Oban.option()]) :: Supervisor.child_spec()
  def child_spec(opts) do
    opts
    |> Oban.child_spec()
    |> Supervisor.child_spec(start: {__MODULE__, :start_link, [opts]})
  end

  @doc false
  @spec start_link([Oban.option()]) :: Supervisor.on_start()
  def start_link(opts) do
    conf = Oban.Config.new(opts)

    try_recover(conf)

    Oban.start_link(opts)
  end

  defp try_recover(%Oban.Config{} = conf) do
    with :disabled <- conf.testing,
         queues when queues != [] <- conf.queues,
         {:ok, {rescued, discarded}} <- recover(conf) do
      Logger.info("#{rescued} rescued, #{discarded} discarded on #{conf.node}")
    else
      _ -> :error
    end
  end

  defp recover(%Oban.Config{} = conf) do
    orphans =
      Oban.Job
      |> where(state: "executing")
      |> where([j], fragment("(?)[1] = ?", j.attempted_by, ^conf.node))

    rescued =
      orphans
      |> where([j], j.attempt < j.max_attempts)
      |> update(set: [state: "available"])

    discarded =
      orphans
      |> where([j], j.attempt >= j.max_attempts)
      |> update(set: [state: "discarded", discarded_at: ^DateTime.utc_now()])

    conf.repo.transaction(fn ->
      {rescued, _} = conf.repo.update_all(rescued, [])
      {discarded, _} = conf.repo.update_all(discarded, [])
      {rescued, discarded}
    end)
  end
end
