import Config

if System.get_env("AWS_REGION", "ca-central-1") != "ca-central-1" do
  raise "Customer infrastructure must use ca-central-1"
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/business start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") == "true" do
  config :business, BusinessWeb.Endpoint, server: true
end

# The business's name, shown in the header, page titles and email.
# SHOP_NAME is the older spelling, honoured only when BUSINESS_NAME is absent.
# Both environment overrides take precedence over the optional generated data.
if business_name = System.get_env("BUSINESS_NAME") || System.get_env("SHOP_NAME") do
  config :business, :business_name, business_name
else
  case File.read(Application.app_dir(:business, "priv/business.json")) do
    {:ok, json} ->
      case Jason.decode!(json) do
        %{"name" => name} when is_binary(name) ->
          config :business, :business_name, name

        _other ->
          raise "priv/business.json must contain a string name"
      end

    {:error, :enoent} ->
      :ok

    {:error, reason} ->
      raise "Cannot read priv/business.json: #{:file.format_error(reason)}"
  end
end

if config_env() == :prod and System.get_env("CUSTOMER_EXPLORATION") != "true" do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  database_host = URI.parse(database_url).host || raise("DATABASE_URL must include a hostname")

  database_tls =
    if System.get_env("DATABASE_SSL", "true") == "false" do
      false
    else
      ca_path =
        System.get_env("DATABASE_CA_CERT_PATH") ||
          Application.app_dir(:business, "priv/cert/ca-central-1-bundle.pem")

      [
        verify: :verify_peer,
        server_name_indication: String.to_charlist(database_host),
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)],
        cacertfile: ca_path
      ]
    end

  config :business, Business.Repo,
    ssl: database_tls,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  # Links in emails and redirects. Hosting sits behind TLS on 443; a laptop
  # (docker-compose.yml) is plain http on the app's own port.
  url_config =
    case System.get_env("PHX_SCHEME") do
      "http" ->
        [host: host, port: String.to_integer(System.get_env("PORT") || "4000"), scheme: "http"]

      _ ->
        [host: host, port: 443, scheme: "https"]
    end

  port = String.to_integer(System.get_env("PORT") || "4000")

  config :business, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :business, BusinessWeb.Endpoint,
    url: url_config,
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :business, BusinessWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :business, BusinessWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # Transactional email (magic links) goes out through Amazon SES, signed
  # with the instance role's credentials: ExAws fetches them from instance
  # metadata, so no access key is configured anywhere. AWS_REGION is the
  # region SES is used in; ca-central-1 unless told otherwise.
  # MAIL_ADAPTER=logger prints outgoing mail (sign-in links included) to the
  # log instead of sending it: what docker-compose.yml uses on a laptop.
  case System.get_env("MAIL_ADAPTER") do
    "logger" -> config :business, Business.Mailer, adapter: Swoosh.Adapters.Logger, level: :info
    _ -> config :business, Business.Mailer, adapter: Swoosh.Adapters.ExAwsAmazonSES
  end

  config :business, :mail_from, System.get_env("MAIL_FROM") || "noreply@#{host}"

  config :ex_aws,
    http_client: ExAws.Request.Req,
    json_codec: Jason,
    access_key_id: [:instance_role],
    secret_access_key: [:instance_role],
    region: System.get_env("AWS_REGION") || "ca-central-1"
end

config :business, :website_preview_secret, System.get_env("WEBSITE_PREVIEW_SECRET")

config :business, :media_bucket, System.get_env("MEDIA_BUCKET") || System.get_env("AWS_S3_BUCKET")
config :business, :aws_credentials_file, System.get_env("AWS_CREDENTIALS_FILE")

# The standard AWS container credentials endpoint takes precedence over the file.
container_credentials =
  if uri = System.get_env("AWS_CONTAINER_CREDENTIALS_FULL_URI") do
    %{uri: uri, token_file: System.get_env("AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE")}
  end

config :business, :aws_container_credentials, container_credentials

config :business,
       :trusted_proxy_ips,
       String.split(System.get_env("TRUSTED_PROXY_IPS") || "", ",", trim: true)

if (container_credentials || System.get_env("AWS_CREDENTIALS_FILE")) &&
     System.get_env("MAIL_ADAPTER") not in ["logger", "disabled"] do
  config :business, Business.Mailer, adapter: Business.MailAdapter
end

config :business, :lead_notifications, System.get_env("LEAD_NOTIFICATIONS") != "false"

if System.get_env("MAIL_ADAPTER") == "disabled" do
  config :business, Business.Mailer, adapter: Business.DisabledMailAdapter
end

# An isolated local working copy never inherits production endpoints or credentials.
if System.get_env("CUSTOMER_EXPLORATION") == "true" do
  host = System.fetch_env!("EXPLORATION_HOST")
  secret = System.fetch_env!("SECRET_KEY_BASE")
  parent = System.fetch_env!("EXPLORATION_PARENT_ORIGIN")
  platform = System.get_env("EXPLORATION_PLATFORM_ORIGIN")
  media = System.get_env("EXPLORATION_MEDIA_ORIGIN")

  for origin <- Enum.reject([parent, platform, media], &is_nil/1) do
    uri = URI.parse(origin)

    unless uri.scheme == "https" and is_binary(uri.host) and
             Regex.match?(~r/\A[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\z/, uri.host) and
             uri.userinfo == nil and
             uri.path in [nil, ""] and uri.query == nil and uri.fragment == nil do
      raise "Exploration origins must be explicit HTTPS origins"
    end
  end

  config :business, :exploration, %{
    parent_origin: parent,
    platform_origin: platform,
    media_origin: media
  }

  config :business, Business.Repo,
    url: nil,
    hostname: nil,
    username: "developer",
    password: nil,
    database: "exploration",
    socket_dir: "/var/run/postgresql",
    ssl: false,
    pool_size: 2

  config :business, BusinessWeb.Endpoint,
    http: [ip: {127, 0, 0, 1}, port: 4000],
    url: [host: host, scheme: "https", port: 443],
    check_origin: ["https://" <> host],
    secret_key_base: secret,
    server: System.get_env("PHX_SERVER") == "true"

  config :business, Business.Mailer, adapter: Business.DisabledMailAdapter
  config :business, :lead_notifications, false
  config :business, :aws_credentials_file, nil
  config :business, :aws_container_credentials, nil
  config :business, :media_bucket, nil
  config :business, :dns_cluster_query, nil
  config :ex_aws, access_key_id: [], secret_access_key: []
end
