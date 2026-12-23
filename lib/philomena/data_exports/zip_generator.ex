defmodule Philomena.DataExports.ZipGenerator do
  @moduledoc """
  ZIP file generator for an export.
  """

  alias Philomena.Native

  @doc """
  Write the ZIP file for the given aggregate data.

  Each entry pairs a filename with a stream of iodata. Stop at the first
  failure to open, write, or finish the archive.
  """
  @spec generate(Path.t(), Enumerable.t({String.t(), Enumerable.t(iodata())})) :: :ok | :error
  def generate(filename, aggregate) do
    with {:ok, zip} <- Native.zip_open_writer(filename),
         :ok <- stream_aggregate(zip, aggregate) do
      Native.zip_finish(zip)
    else
      _ ->
        :error
    end
  end

  @spec stream_aggregate(reference(), Enumerable.t()) :: :ok | :error
  defp stream_aggregate(zip, aggregate) do
    Enum.reduce_while(aggregate, :ok, fn {name, content_stream}, _ ->
      with :ok <- Native.zip_start_file(zip, name),
           :ok <- stream_file_data(zip, content_stream) do
        {:cont, :ok}
      else
        :error ->
          {:halt, :error}
      end
    end)
  end

  @spec stream_file_data(reference(), Enumerable.t(iodata())) :: :ok | :error
  defp stream_file_data(zip, content_stream) do
    Enum.reduce_while(content_stream, :ok, fn iodata, _ ->
      case Native.zip_write(zip, IO.iodata_to_binary(iodata)) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end
end
