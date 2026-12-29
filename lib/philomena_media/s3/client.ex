defmodule PhilomenaMedia.S3.Client do
  @moduledoc """
  HTTP-level interaction with AWS S3 API.
  """

  @typedoc "Bucket URL and ReqS3 options."
  @type backend :: %{bucket: String.t(), options: Keyword.t()}

  # Retry configuration.
  @max_retries 19

  # Retry delay configuration (milliseconds).
  @base_delay 10
  @max_delay 10_000

  # Timeout configuration.
  @receive_timeout 30_000

  @doc """
  Enumerate available S3 backends.
  """
  @spec backends() :: [backend()]
  def backends do
    primary = %{
      bucket: Application.fetch_env!(:philomena, :s3_primary_bucket),
      options: Application.fetch_env!(:philomena, :s3_primary_options)
    }

    if bucket = Application.get_env(:philomena, :s3_secondary_bucket) do
      [
        primary,
        %{bucket: bucket, options: Application.fetch_env!(:philomena, :s3_secondary_options)}
      ]
    else
      [primary]
    end
  end

  @doc """
  Perform a request to the given backend.
  """
  @spec request(backend(), Keyword.t()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def request(backend, request) do
    Req.new(
      decode_body: false,
      redirect: false,
      receive_timeout: @receive_timeout,
      retry: :transient,
      max_retries: @max_retries,
      retry_delay: &exponential_backoff_full_jitter/1
    )
    |> ReqS3.attach(backend.options)
    |> Req.request(request)
  end

  defp exponential_backoff_full_jitter(attempt) do
    max_delay = min(@max_delay, @base_delay * 2 ** attempt)

    :rand.uniform(max_delay)
  end
end
