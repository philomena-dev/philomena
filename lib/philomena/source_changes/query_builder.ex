defmodule Philomena.SourceChanges.QueryBuilder do
  @moduledoc false

  import Ecto.Query, warn: false

  alias Philomena.SourceChanges.SourceChange
  alias Philomena.SourceChanges.SourceChangeSource
  alias Philomena.SourceChanges.QueryForm

  @doc """
  Builds a source change query for the given parameters.

  ## Parameters

    * `added` - Only include edits containing at least one matching URL change

  Returns `{:ok, query, query_form}` with a queryable that can be used with
  `Repo.paginate/2`, or `{:error, changeset}` if the provided parameters are
  invalid.
  """
  @spec build_query(map()) ::
          {:ok, Ecto.Query.t(), QueryForm.t()} | {:error, Ecto.Changeset.t()}
  def build_query(params \\ %{}) do
    with {:ok, query_form} <-
           %QueryForm{}
           |> QueryForm.changeset(params)
           |> Ecto.Changeset.apply_action(:create) do
      query =
        SourceChange
        |> from(as: :source_change)
        |> maybe_filter_added(query_form)
        |> order_by(desc: :created_at, desc: :id)

      {:ok, query, query_form}
    end
  end

  defp maybe_filter_added(query, %QueryForm{added: nil}), do: query

  defp maybe_filter_added(query, %QueryForm{added: added}) do
    matching_sources =
      from source in SourceChangeSource,
        where: source.source_change_id == parent_as(:source_change).id,
        where: source.added == ^added

    where(query, exists(matching_sources))
  end
end
