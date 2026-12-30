defmodule Business.RuntimeCredentialsTest do
  use ExUnit.Case, async: true

  alias Business.RuntimeCredentials

  @now ~U[2026-01-01 00:00:00Z]
  @unavailable {:error, :credentials_unavailable}

  # Credentials are kept for each endpoint, so each test has its own.
  setup context do
    path = context.test |> :erlang.phash2() |> Integer.to_string()

    %{
      container: %{uri: "http://127.0.0.1:992/#{path}", token_file: "/host/token"}
    }
  end

  describe "the container credentials endpoint" do
    test "signs its request with the token file and maps the standard answer", context do
      assert {:ok, credentials} = read(context, 200, document())

      assert credentials == [
               access_key_id: "synthetic-key",
               secret_access_key: "synthetic-secret",
               token: "synthetic-token",
               region: "ca-central-1"
             ]

      assert_received {:requested, options}
      assert options[:url] == context.container.uri
      assert options[:headers] == [{"authorization", "host-token"}]
      assert options[:redirect] == false
      assert options[:retry] == false
    end

    test "is asked again only shortly before the credentials expire", context do
      expiry = DateTime.add(@now, 600)
      assert {:ok, first} = read(context, 200, document(expiry: expiry))
      assert_received {:requested, _}

      renewed = document(key: "renewed-key", expiry: DateTime.add(@now, 1200))

      assert {:ok, ^first} = read(context, 200, renewed, now: DateTime.add(@now, 569))
      refute_received {:requested, _}

      assert {:ok, second} = read(context, 200, renewed, now: DateTime.add(@now, 570))
      assert_received {:requested, _}
      assert second[:access_key_id] == "renewed-key"
    end

    test "never returns kept credentials that have expired", context do
      assert {:ok, _} = read(context, 200, document(expiry: DateTime.add(@now, 600)))
      assert read(context, 403, "{}", now: DateTime.add(@now, 600)) == @unavailable
    end

    test "is asked again after a failure", context do
      assert read(context, 403, "{}") == @unavailable
      assert {:ok, _} = read(context, 200, document())
    end

    test "refuses an answer that is expired, malformed or not successful", context do
      for {status, body} <- [
            {200, document(expiry: DateTime.add(@now, 30))},
            {200, document(expiry: "tomorrow")},
            {200, document(expiry: nil)},
            {200, document(key: "")},
            {200, document(secret: nil)},
            {200, document(token: 7)},
            {200, "{}"},
            {200, "[]"},
            {200, "not json"},
            {200, nil},
            {302, document()},
            {403, document()},
            {500, ""}
          ] do
        assert read(context, status, body) == @unavailable, inspect({status, body})
      end
    end

    test "refuses a connection error", context do
      request = fn _ -> {:error, %RuntimeError{message: "econnrefused"}} end

      assert RuntimeCredentials.read(
               container: context.container,
               now: @now,
               read_file: fn _ -> {:ok, "host-token"} end,
               request: request
             ) == @unavailable
    end

    test "is never asked with a missing or unsafe token", context do
      for token <- [{:error, :enoent}, {:ok, ""}, {:ok, "one\r\nx-other: two"}, {:ok, "a b"}] do
        assert read(context, 200, document(), token: token) == @unavailable, inspect(token)
      end

      context = put_in(context.container.token_file, nil)
      assert read(context, 200, document()) == @unavailable
      refute_received {:requested, _}
    end

    test "sends the token to a literal loopback address over HTTP only", context do
      for uri <- [
            "http://169.254.170.2/credentials",
            "http://10.0.0.1/credentials",
            "http://localhost/credentials",
            "http://127.0.0.1.example.ca/credentials",
            "http://127.0.0.1@example.ca/credentials",
            "http://user@127.0.0.1/credentials",
            "https://127.0.0.1/credentials",
            "file:///credentials",
            "/credentials",
            "http://",
            "http://[::2]/credentials",
            "not a uri",
            ""
          ] do
        context = put_in(context.container.uri, uri)
        assert read(context, 200, document()) == @unavailable, uri
        refute_received {:requested, _}
      end
    end

    test "accepts IPv6 loopback", context do
      context = put_in(context.container.uri, "http://[::1]:992/ipv6")
      assert {:ok, _} = read(context, 200, document())
    end

    test "takes precedence over the file and never falls back to it", context do
      read_file = fn
        "/host/token" -> {:ok, "host-token"}
        "/host/credentials" -> flunk("The file was read")
      end

      assert RuntimeCredentials.read(
               container: context.container,
               file: "/host/credentials",
               now: @now,
               read_file: read_file,
               request: fn _ -> {:ok, %{status: 403, body: "{}"}} end
             ) == @unavailable
    end
  end

  describe "the renewed file" do
    test "is read on each call when there is no endpoint" do
      file = fn key -> document(key: key, token_field: "SessionToken") end

      assert {:ok, first} = read_renewed({:ok, file.("first-key")})
      assert first[:access_key_id] == "first-key"
      assert first[:token] == "synthetic-token"
      assert first[:region] == "ca-central-1"

      assert {:ok, second} = read_renewed({:ok, file.("second-key")})
      assert second[:access_key_id] == "second-key"
    end

    test "is refused when it is missing, expired or malformed" do
      expired = document(token_field: "SessionToken", expiry: DateTime.add(@now, -60))

      for answer <- [{:error, :enoent}, {:ok, expired}, {:ok, "{"}, {:ok, document()}] do
        assert read_renewed(answer) == @unavailable, inspect(answer)
      end
    end
  end

  test "no configured source is unavailable" do
    assert RuntimeCredentials.read(container: nil, file: nil, now: @now) == @unavailable
  end

  defp read(context, status, body, options \\ []) do
    test = self()

    RuntimeCredentials.read(
      container: context.container,
      file: nil,
      now: Keyword.get(options, :now, @now),
      read_file: fn "/host/token" -> Keyword.get(options, :token, {:ok, "host-token\n"}) end,
      request: fn request ->
        send(test, {:requested, request})
        {:ok, %{status: status, body: body}}
      end
    )
  end

  defp read_renewed(answer) do
    RuntimeCredentials.read(
      container: nil,
      file: "/host/credentials",
      now: @now,
      read_file: fn "/host/credentials" -> answer end,
      request: fn _ -> flunk("The endpoint was asked") end
    )
  end

  defp document(options \\ []) do
    Jason.encode!(%{
      "AccessKeyId" => Keyword.get(options, :key, "synthetic-key"),
      "SecretAccessKey" => Keyword.get(options, :secret, "synthetic-secret"),
      Keyword.get(options, :token_field, "Token") =>
        Keyword.get(options, :token, "synthetic-token"),
      "Expiration" => Keyword.get(options, :expiry, DateTime.add(@now, 600))
    })
  end
end
