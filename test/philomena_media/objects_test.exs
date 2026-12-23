defmodule PhilomenaMedia.ObjectsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Plug.Conn

  alias PhilomenaMedia.Objects

  @config_keys [
    :s3_primary_bucket,
    :s3_primary_options,
    :s3_secondary_bucket,
    :s3_secondary_options
  ]

  setup do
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

  test "creates each bucket with its own region and credentials" do
    assert :ok = Objects.create_buckets()

    assert_received {:request,
                     %{method: "PUT", host: "east.example.com", request_path: "/primary/"} = east}

    assert Req.Test.raw_body(east) == ""
    assert [signature] = get_req_header(east, "authorization")
    assert signature =~ ~r{Credential=east/\d+/us-east-1/s3/aws4_request}

    assert_received {:request,
                     %{method: "PUT", host: "west.example.com", request_path: "/replica/"} = west}

    assert Req.Test.raw_body(west) =~ "<LocationConstraint>us-west-2</LocationConstraint>"
    assert [signature] = get_req_header(west, "authorization")
    assert signature =~ ~r{Credential=west/\d+/us-west-2/s3/aws4_request}
  end

  test "streams the complete file to both backends with its size and detected type" do
    path = Philomena.ImagesFixtures.png_upload().path
    File.write!(path, :binary.copy(<<0>>, 1_100_000), [:append])
    contents = File.read!(path)

    assert :ok = Objects.put("folder/image", path)

    for path <- ["/primary/folder/image", "/replica/folder/image"] do
      assert_received {:request, %{method: "PUT", request_path: ^path} = conn}
      assert get_req_header(conn, "content-type") == ["image/png"]
      assert get_req_header(conn, "content-length") == [to_string(byte_size(contents))]
      assert get_req_header(conn, "x-amz-content-sha256") == ["UNSIGNED-PAYLOAD"]
      assert Req.Test.raw_body(conn) == contents
    end
  end

  test "falls back to the replica and writes only the successful response chunks" do
    path = Briefly.create!()

    Req.Test.stub(Objects, fn
      %{method: "GET", request_path: "/primary/file"} = conn ->
        send_resp(conn, 404, "missing")

      %{method: "GET", request_path: "/replica/file"} = conn ->
        conn = send_chunked(conn, 200)
        {:ok, conn} = chunk(conn, <<0, 255>>)
        {:ok, conn} = chunk(conn, "more")
        conn
    end)

    assert capture_log(fn -> assert :ok = Objects.download_file("file", path) end) =~ "HTTP 404"
    assert File.read!(path) == <<0, 255, "more">>
  end

  test "raises when every download fails without writing an error response" do
    path = Briefly.create!()
    File.write!(path, "original")
    Req.Test.stub(Objects, &send_resp(&1, 403, "denied"))

    capture_log(fn ->
      assert_raise RuntimeError, ~r/Failed to download file/, fn ->
        Objects.download_file("file", path)
      end
    end)

    assert File.read!(path) == "original"
  end

  test "copies directly within each bucket using encoded keys" do
    assert :ok = Objects.copy("src/a+b #?.png", "dest/café.png")

    for bucket <- ["primary", "replica"] do
      path = "/#{bucket}/dest/caf%C3%A9.png"
      assert_received {:request, %{method: "PUT", request_path: ^path} = conn}
      assert get_req_header(conn, "x-amz-copy-source") == ["/#{bucket}/src/a%2Bb%20%23%3F.png"]
      assert Req.Test.raw_body(conn) == ""
    end

    refute_received {:request, _}
  end

  test "reports copy errors embedded in a 200 response" do
    Req.Test.stub(Objects, fn
      %{host: "east.example.com"} = conn ->
        send_resp(conn, 200, "<CopyObjectResult/>")

      %{host: "west.example.com"} = conn ->
        send_resp(conn, 200, "<Error><Code>SlowDown</Code></Error>")
    end)

    log = capture_log(fn -> assert :ok = Objects.copy("src", "dest") end)
    assert log =~ "SlowDown"
    assert log =~ "s3://replica/dest"
  end

  test "deletes a single object with only the primary configured" do
    Application.delete_env(:philomena, :s3_secondary_bucket)

    assert :ok = Objects.delete("folder/key")
    assert_received {:request, %{method: "DELETE", request_path: "/primary/folder/key"}}
    refute_received {:request, _}
  end

  test "sends a checksummed, XML-escaped batch delete to each bucket" do
    assert :ok = Objects.delete_multiple(["a&b", "café<1>"])

    for path <- ["/primary/", "/replica/"] do
      assert_received {:request,
                       %{method: "POST", request_path: ^path, query_string: "delete"} = conn}

      body = Req.Test.raw_body(conn)
      assert body =~ "<Object><Key>a&amp;b</Key></Object>"
      assert body =~ "<Object><Key>café&lt;1&gt;</Key></Object>"
      assert get_req_header(conn, "content-md5") == [Base.encode64(:crypto.hash(:md5, body))]
    end
  end

  test "reports per-key deletion errors embedded in a 200 response" do
    Req.Test.stub(Objects, fn conn ->
      send_resp(conn, 200, """
      <DeleteResult>
        <Deleted><Key>first</Key></Deleted>
        <Error><Key>second</Key><Code>AccessDenied</Code></Error>
      </DeleteResult>
      """)
    end)

    log = capture_log(fn -> assert :ok = Objects.delete_multiple(["first", "second"]) end)
    assert log =~ "AccessDenied"
    assert log =~ "S3.delete_objects failed for all (2) backends"
  end
end
