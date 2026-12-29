defmodule PhilomenaMedia.ObjectsHelpers do
  @moduledoc """
  Configure two stubbed S3 backends for synchronous storage tests.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]
  import Plug.Conn

  alias PhilomenaMedia.Objects

  @config_keys [
    :s3_primary_bucket,
    :s3_primary_options,
    :s3_secondary_bucket,
    :s3_secondary_options
  ]

  def stub_backends(%{async: false}) do
    original = Map.new(@config_keys, &{&1, Application.get_env(:philomena, &1)})

    on_exit(fn ->
      Enum.each(original, fn
        {key, nil} -> Application.delete_env(:philomena, key)
        {key, value} -> Application.put_env(:philomena, key, value)
      end)
    end)

    Application.put_env(:philomena, :s3_primary_bucket, "primary")
    Application.put_env(:philomena, :s3_primary_options, options("east", "us-east-1"))
    Application.put_env(:philomena, :s3_secondary_bucket, "replica")
    Application.put_env(:philomena, :s3_secondary_options, options("west", "us-west-2"))

    owner = self()

    Req.Test.stub(Objects, fn conn ->
      send(owner, {:request, conn})
      send_resp(conn, 200, "")
    end)

    :ok
  end

  defp options(host, region) do
    [
      aws_endpoint_url_s3: "https://#{host}.example.com",
      aws_sigv4: [region: region, access_key_id: host, secret_access_key: "secret"],
      plug: {Req.Test, Objects},
      retry: false
    ]
  end
end
