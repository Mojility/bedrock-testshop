defmodule Business.RuntimeIntegrationTest do
  use BusinessWeb.ConnCase, async: false

  alias Business.Leads.RateLimiter
  alias BusinessWeb.Plugs.TrustedProxy
  alias Plug.Conn
  alias Plug.SSL

  test "rehearsal mail cannot be re-enabled by a credentials file" do
    names = ~w(MAIL_ADAPTER AWS_CREDENTIALS_FILE DATABASE_URL SECRET_KEY_BASE)
    old = Map.new(names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(old, fn {key, value} ->
        if value, do: System.put_env(key, value), else: System.delete_env(key)
      end)
    end)

    System.put_env("MAIL_ADAPTER", "disabled")
    System.put_env("AWS_CREDENTIALS_FILE", "/tmp/inert-rehearsal-file")
    System.put_env("DATABASE_URL", "ecto://synthetic:synthetic@localhost/synthetic")
    System.put_env("SECRET_KEY_BASE", String.duplicate("synthetic", 8))

    for env <- [:test, :prod] do
      config = Config.Reader.read!(Path.expand("../../config/runtime.exs", __DIR__), env: env)
      assert config[:business][Business.Mailer][:adapter] == Business.DisabledMailAdapter
    end

    assert {:ok, _} = Business.DisabledMailAdapter.deliver(Swoosh.Email.new(), [])
  end

  test "standalone proxy visitors use separate submission buckets" do
    old = Application.get_env(:business, :trusted_proxy_ips, [])
    on_exit(fn -> Application.put_env(:business, :trusted_proxy_ips, old) end)
    Application.put_env(:business, :trusted_proxy_ips, ["127.0.0.1", "::1"])

    address = fn value ->
      Plug.Test.conn(:post, "/leads")
      |> Conn.put_req_header("x-forwarded-for", value)
      |> TrustedProxy.call([])
      |> Map.fetch!(:remote_ip)
    end

    one = address.("192.0.2.201")
    two = address.("192.0.2.202")

    Enum.each(1..RateLimiter.limit(), fn _ ->
      assert RateLimiter.allow?(one)
    end)

    refute RateLimiter.allow?(one)
    assert RateLimiter.allow?(two)
  end

  test "runtime configuration refuses a non-Canadian AWS region" do
    old = System.get_env("AWS_REGION")

    on_exit(fn ->
      if old, do: System.put_env("AWS_REGION", old), else: System.delete_env("AWS_REGION")
    end)

    System.put_env("AWS_REGION", "us-east-1")

    assert_raise RuntimeError, "Customer infrastructure must use ca-central-1", fn ->
      Config.Reader.read!(Path.expand("../../config/runtime.exs", __DIR__), env: :test)
    end
  end

  test "untrusted forwarding headers do not change the client address" do
    conn = Plug.Test.conn(:get, "/") |> Conn.put_req_header("x-forwarded-for", "1.2.3.4")
    assert TrustedProxy.call(conn, []).remote_ip == conn.remote_ip
    old = Application.get_env(:business, :trusted_proxy_ips, [])
    on_exit(fn -> Application.put_env(:business, :trusted_proxy_ips, old) end)
    Application.put_env(:business, :trusted_proxy_ips, ["127.0.0.1"])
    conn = Conn.put_req_header(conn, "x-forwarded-for", "9.9.9.9, 1.2.3.4")
    assert TrustedProxy.call(conn, []).remote_ip == {1, 2, 3, 4}
  end

  test "readiness checks the database", %{conn: conn} do
    assert json_response(get(conn, "/health/ready"), 200)["runtime_version"] == 1
  end

  test "either credentials source signs mail, and media takes either bucket name" do
    names =
      ~w(MAIL_ADAPTER AWS_CREDENTIALS_FILE AWS_CONTAINER_CREDENTIALS_FULL_URI
         AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE MEDIA_BUCKET AWS_S3_BUCKET
         DATABASE_URL SECRET_KEY_BASE)

    old = Map.new(names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(old, fn {key, value} ->
        if value, do: System.put_env(key, value), else: System.delete_env(key)
      end)
    end)

    business = fn settings ->
      Enum.each(names, &System.delete_env/1)
      System.put_env("DATABASE_URL", "ecto://synthetic:synthetic@localhost/synthetic")
      System.put_env("SECRET_KEY_BASE", String.duplicate("synthetic", 8))
      System.put_env(settings)

      Config.Reader.read!(Path.expand("../../config/runtime.exs", __DIR__), env: :prod)[:business]
    end

    none = business.(%{})
    assert none[Business.Mailer][:adapter] == Swoosh.Adapters.ExAwsAmazonSES
    assert none[:aws_container_credentials] == nil
    assert none[:media_bucket] == nil

    file = business.(%{"AWS_CREDENTIALS_FILE" => "/host/file", "MEDIA_BUCKET" => "own"})
    assert file[Business.Mailer][:adapter] == Business.MailAdapter
    assert file[:aws_credentials_file] == "/host/file"
    assert file[:aws_container_credentials] == nil
    assert file[:media_bucket] == "own"

    container = %{
      "AWS_CONTAINER_CREDENTIALS_FULL_URI" => "http://127.0.0.1:992/credentials",
      "AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE" => "/host/token",
      "AWS_S3_BUCKET" => "standard"
    }

    config = business.(container)
    assert config[Business.Mailer][:adapter] == Business.MailAdapter
    assert config[:media_bucket] == "standard"

    assert config[:aws_container_credentials] ==
             %{uri: "http://127.0.0.1:992/credentials", token_file: "/host/token"}

    assert business.(Map.put(container, "MEDIA_BUCKET", "own"))[:media_bucket] == "own"

    assert business.(Map.put(container, "MAIL_ADAPTER", "disabled"))[Business.Mailer][:adapter] ==
             Business.DisabledMailAdapter
  end

  test "production redirects browser HTTP but accepts trusted TLS termination and private readiness" do
    config = Config.Reader.read!(Path.expand("../../config/prod.exs", __DIR__), env: :prod)
    ssl = SSL.init(config[:business][BusinessWeb.Endpoint][:force_ssl])
    plain = Plug.Test.conn(:get, "http://business.example.ca/") |> SSL.call(ssl)
    assert plain.status == 301
    assert Conn.get_resp_header(plain, "location") == ["https://business.example.ca/"]

    terminated =
      Plug.Test.conn(:get, "http://business.example.ca/")
      |> Conn.put_req_header("x-forwarded-proto", "https")
      |> SSL.call(ssl)

    refute terminated.halted
    assert terminated.scheme == :https

    health = Plug.Test.conn(:get, "http://localhost/health/ready") |> SSL.call(ssl)
    refute health.halted
  end

  test "database TLS verifies the configured server and supports an operator CA bundle" do
    names = ~w(DATABASE_URL DATABASE_SSL DATABASE_CA_CERT_PATH SECRET_KEY_BASE AWS_REGION)
    original = Map.new(names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(original, fn {key, value} ->
        if value, do: System.put_env(key, value), else: System.delete_env(key)
      end)
    end)

    System.put_env("DATABASE_URL", "ecto://runtime:synthetic@db.example.ca/customer")
    System.put_env("SECRET_KEY_BASE", String.duplicate("synthetic", 8))
    System.put_env("AWS_REGION", "ca-central-1")
    System.delete_env("DATABASE_SSL")
    System.delete_env("DATABASE_CA_CERT_PATH")
    path = Path.expand("../../config/runtime.exs", __DIR__)
    config = Config.Reader.read!(path, env: :prod)
    ssl = config[:business][Business.Repo][:ssl]
    assert ssl[:verify] == :verify_peer
    assert ssl[:server_name_indication] == ~c"db.example.ca"
    assert is_function(ssl[:customize_hostname_check][:match_fun], 2)
    assert ssl[:cacertfile] == Application.app_dir(:business, "priv/cert/ca-central-1-bundle.pem")
    assert ssl[:cacertfile] |> File.read!() |> :public_key.pem_decode() |> length() == 3
    refute Keyword.has_key?(ssl, :cacerts)

    System.put_env("DATABASE_CA_CERT_PATH", "/run/database/ca.pem")
    ssl = Config.Reader.read!(path, env: :prod)[:business][Business.Repo][:ssl]
    assert ssl[:verify] == :verify_peer
    assert ssl[:cacertfile] == "/run/database/ca.pem"
    refute Keyword.has_key?(ssl, :cacerts)

    System.put_env("DATABASE_SSL", "false")
    assert Config.Reader.read!(path, env: :prod)[:business][Business.Repo][:ssl] == false
  end
end
