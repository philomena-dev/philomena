defmodule PhilomenaMedia.Objects do
  @moduledoc """
  Replication wrapper for object storage backends.

  While cloud services can be an inexpensive way to access large amounts of storage, they
  are inherently less available than local file-based storage. For this reason, it is generally
  recommended to maintain a secondary storage provider, such as in the
  [3-2-1 backup strategy](https://www.backblaze.com/blog/the-3-2-1-backup-strategy/).

  Functions in this module replicate operations on both the primary and secondary storage
  providers. Alternatively, a mode with only a primary storage provider is supported.

  Requests use `m:ReqS3` with an S3-compatible endpoint, such as the
  [s3proxy](https://github.com/gaul/s3proxy) service used in development.

  `config/runtime.exs` sets `:s3_primary_bucket` and `:s3_primary_options` from
  the S3 and AWS environment variables. Set `ALT_S3_BUCKET` and the corresponding
  `ALT_` variables to configure a second backend. Each backend has its own
  `:aws_endpoint_url_s3` and `:aws_sigv4` options.

  Reads try the primary first. Writes run concurrently on all configured
  backends and return `:error` if any backend fails.
  """
  alias PhilomenaMedia.Mime
  alias PhilomenaMedia.S3.Api
  alias PhilomenaMedia.S3.Client

  require Logger

  @type key :: Api.key()

  @chunk_size 1_048_576

  @doc """
  Creates S3 buckets for all configured storage backends.
  """
  @spec create_buckets() :: :ok | :error
  def create_buckets do
    replicate_request(:create_bucket, fn backend ->
      Api.create_bucket(backend.bucket, backend.options[:aws_sigv4][:region])
    end)
  end

  @doc """
  Fetch a key from the storage backend and write it into the destination path.

  ## Example

      key = "2024/1/1/5/full.png"
      Objects.download_file(key, file_path)

  """
  # sobelow_skip ["Traversal.FileModule"]
  @spec download_file(key(), Path.t()) :: :ok
  def download_file(key, file_path) do
    destination = File.stream!(file_path)

    success? =
      Enum.any?(Client.backends(), fn backend ->
        options =
          backend.bucket
          |> Api.get_object(key)
          |> Keyword.put(:into, destination)

        request(backend, :get_object, options) == :ok
      end)

    if not success? do
      raise "Failed to download #{key} from all S3 backends"
    end

    :ok
  end

  @doc """
  Stream a file to storage with the content type supplied by the caller.

  ## Example

      key = "2024/1/1/5/full.png"
      Objects.put(key, file_path, "image/png")

  """
  # sobelow_skip ["Traversal.FileModule"]
  @spec put(key(), Path.t(), Mime.t()) :: :ok | :error
  def put(key, file_path, content_type) do
    size = File.stat!(file_path).size
    body = File.stream!(file_path, @chunk_size)

    replicate_request(:put_object, fn backend ->
      Api.put_object(backend.bucket, key, body, content_type: content_type, content_length: size)
    end)
  end

  @doc """
  Copies an object within each backend, overwriting the destination if it exists.

  ## Example

      source_key = "2024/1/1/5/full.png"
      dest_key = "2024/1/1/5-a5323e542e0f/full.png"
      Objects.copy(source_key, dest_key)

  """
  @spec copy(key(), key()) :: :ok | :error
  def copy(source_key, dest_key) do
    replicate_request(:copy_object, &Api.copy_object(&1.bucket, source_key, dest_key))
  end

  @doc """
  Removes the key from storage.

  ## Example

      key = "2024/1/1/5/full.png"
      Objects.delete(key)

  """
  @spec delete(key()) :: :ok | :error
  def delete(key) do
    replicate_request(:delete_object, &Api.delete_object(&1.bucket, key))
  end

  @doc """
  Removes all given keys from storage.

  ## Example

      keys = [
        "2024/1/1/5/full.png",
        "2024/1/1/5/small.png",
        "2024/1/1/5/thumb.png",
        "2024/1/1/5/thumb_tiny.png"
      ]
      Objects.delete_multiple(keys)

  """
  @spec delete_multiple([key()]) :: :ok | :error
  def delete_multiple(keys) do
    keys
    |> Enum.chunk_every(1000)
    |> Enum.reduce(:ok, fn batch, result ->
      case replicate_request(:delete_objects, &Api.delete_objects(&1.bucket, batch)) do
        :ok -> result
        :error -> :error
      end
    end)
  end

  @spec request(Client.backend(), atom(), Api.request()) :: :ok | :error
  defp request(backend, operation, options) do
    description = "S3.#{operation} #{options[:url]}"
    Logger.debug(description)

    case Client.request(backend, options) do
      {:ok, response} ->
        if Api.success?(operation, response) do
          :ok
        else
          Logger.warning("#{description} failed (HTTP #{response.status}): #{response.body}")
          :error
        end

      {:error, error} ->
        Logger.warning("#{description} failed: #{Exception.message(error)}")
        :error
    end
  end

  @spec replicate_request(atom(), (Client.backend() -> Api.request())) :: :ok | :error
  defp replicate_request(operation, build_options) do
    backends = Client.backends()

    failures =
      backends
      |> Task.async_stream(&request(&1, operation, build_options.(&1)), timeout: :infinity)
      |> Enum.count(&(&1 != {:ok, :ok}))

    cond do
      failures == length(backends) ->
        Logger.error("S3.#{operation} failed for all (#{failures}) backends")
        :error

      failures > 0 ->
        Logger.warning("S3.#{operation} failed for #{failures} backends")
        :error

      true ->
        :ok
    end
  end
end
