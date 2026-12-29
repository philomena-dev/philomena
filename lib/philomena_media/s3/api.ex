defmodule PhilomenaMedia.S3.Api do
  @moduledoc """
  Interaction with AWS S3 API by endpoint name.

  See https://docs.aws.amazon.com/AmazonS3/latest/API/API_Operations_Amazon_Simple_Storage_Service.html
  for a complete reference.
  """

  @typedoc "A bucket name."
  @type bucket :: String.t()

  @typedoc "A key name."
  @type key :: String.t()

  @typedoc "A region name, like `us-east-1`."
  @type region :: String.t()

  @typedoc "Request options suitable for passing to HTTP client."
  @type request :: Keyword.t()

  @doc """
  Create `bucket` in the specified `region`.

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_CreateBucket.html
  """
  @spec create_bucket(bucket(), region()) :: request()
  def create_bucket(bucket, region \\ "us-east-1") do
    url = object_url(bucket, "")

    body =
      case region do
        "us-east-1" ->
          []

        region ->
          xml({
            :CreateBucketConfiguration,
            [xmlns: ~c"http://s3.amazonaws.com/doc/2006-03-01/"],
            [LocationConstraint: [String.to_charlist(region)]]
          })
      end

    [method: :put, url: url, body: body]
  end

  @doc """
  Get object `key` from `bucket`.

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html
  """
  @spec get_object(bucket(), key()) :: request()
  def get_object(bucket, key) do
    [method: :get, url: object_url(bucket, key)]
  end

  @doc """
  Upload the provided `content` to `bucket` at key `key`.

  ## Required options
  - `content_type` is the MIME type of the file.
  - `content_length` is the length of the body.

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_PutObject.html
  """
  @spec put_object(bucket(), key(), term(), Keyword.t()) :: request()
  def put_object(bucket, key, content, opts) do
    content_type = Keyword.fetch!(opts, :content_type)
    content_length = Keyword.fetch!(opts, :content_length)

    [
      method: :put,
      url: object_url(bucket, key),
      headers: [content_type: content_type, content_length: content_length],
      body: content
    ]
  end

  @doc """
  Copy object from `source_key` to `target_key` within `bucket`.

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_CopyObject.html
  """
  @spec copy_object(bucket(), key(), key()) :: request()
  def copy_object(bucket, source_key, target_key) do
    [
      method: :put,
      url: object_url(bucket, target_key),
      headers: [{"x-amz-copy-source", "/#{bucket}/#{encode_key(source_key)}"}],
      body: []
    ]
  end

  @doc """
  Remove object in `bucket` at `key`.

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_DeleteObject.html
  """
  @spec delete_object(bucket(), key()) :: request()
  def delete_object(bucket, key) do
    [method: :delete, url: object_url(bucket, key)]
  end

  @doc """
  Remove multiple objects in `bucket` with names `keys` (up to 1,000).

  https://docs.aws.amazon.com/AmazonS3/latest/API/API_DeleteObjects.html
  """
  # S3 requires a Content-MD5 checksum for DeleteObjects.
  # sobelow_skip ["Crypto.WeakHash"]
  @spec delete_objects(bucket(), [key()]) :: request()
  def delete_objects(bucket, keys) do
    objects = Enum.map(keys, &{:Object, [Key: [String.to_charlist(&1)]]})
    body = xml({:Delete, objects})
    md5 = Base.encode64(:crypto.hash(:md5, body))

    [
      method: :post,
      url: delete_objects_url(bucket),
      body: body,
      headers: [content_type: "application/xml", content_md5: md5]
    ]
  end

  @doc """
  Report whether the API request was successful.

  - For GetObject: only 200 is considered success.
  - For CopyObject and DeleteObjects: success depends on the XML response body.
  - For all others: success is a 2xx response code.
  """
  @spec success?(atom(), Req.Response.t()) :: boolean()
  def success?(operation, response)

  def success?(:get_object, %{status: status}) do
    status == 200
  end

  def success?(operation, %{status: 200, body: body})
      when operation in [:copy_object, :delete_objects] do
    not Regex.match?(~r/<Error[\s>]/, body)
  end

  def success?(_operation, %{status: status}) do
    status in 200..299
  end

  defp xml(element) do
    [element]
    |> :xmerl.export_simple(:xmerl_xml)
    |> IO.chardata_to_string()
  end

  defp object_url(bucket, key) do
    %URI{scheme: "s3", host: bucket, path: "/" <> encode_key(key)}
    |> URI.to_string()
  end

  defp delete_objects_url(bucket) do
    %URI{scheme: "s3", host: bucket, path: "/", query: "delete"}
    |> URI.to_string()
  end

  defp encode_key(key) do
    URI.encode(key, &(&1 == ?/ or URI.char_unreserved?(&1)))
  end
end
