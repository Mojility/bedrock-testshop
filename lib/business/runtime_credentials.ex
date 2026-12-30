defmodule Business.RuntimeCredentials do
  @moduledoc """
  Reads the short-lived AWS credentials that belong only to this application.

  A host supplies them in one of two ways, both set by the operator:

    * the standard AWS container credentials endpoint on a loopback address
      (`AWS_CONTAINER_CREDENTIALS_FULL_URI` with
      `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`), or
    * a file that the host renews (`AWS_CREDENTIALS_FILE`).

  The endpoint is used when both are set. A failure never falls back to the
  other source. Every failure gives the same bounded error, without its cause,
  so that no credential can reach a log.
  """

  alias Business.RuntimeCredentials.Container

  # A request signed now must still be valid when it arrives.
  @margin_seconds 30

  @type credentials :: [
          access_key_id: String.t(),
          secret_access_key: String.t(),
          token: String.t(),
          region: String.t()
        ]

  @doc """
  Returns credentials that are valid at `:now`.

  Options replace the configuration and the effects in tests: `:container` and
  `:file` (the sources), `:now`, `:read_file` and `:request`.
  """
  @spec read(keyword()) :: {:ok, credentials()} | {:error, :credentials_unavailable}
  # Both paths are operator configuration, never request input.
  # sobelow_skip ["Traversal.FileModule"]
  def read(options \\ []) do
    now = Keyword.get_lazy(options, :now, &DateTime.utc_now/0)
    read_file = Keyword.get(options, :read_file, &File.read/1)
    request = Keyword.get(options, :request, &Req.get/1)
    endpoint = configured(options, :container, :aws_container_credentials)
    file = configured(options, :file, :aws_credentials_file)

    result =
      if endpoint,
        do: Container.read(endpoint, now, read_file, request),
        else: read_renewed_file(file, now, read_file)

    with :error <- result, do: {:error, :credentials_unavailable}
  end

  defp read_renewed_file(nil, _now, _read_file), do: :error

  defp read_renewed_file(path, now, read_file) do
    with {:ok, bytes} <- read_file.(path),
         {:ok, credentials, _expiry} <- decode(bytes, "SessionToken", now) do
      {:ok, credentials}
    else
      _ -> :error
    end
  end

  defp configured(options, option, setting),
    do: Keyword.get_lazy(options, option, fn -> Application.get_env(:business, setting) end)

  @doc """
  Checks a credentials document. The two sources differ only in the name of the
  session token field.
  """
  @spec decode(term(), String.t(), DateTime.t()) ::
          {:ok, credentials(), DateTime.t()} | :error
  def decode(bytes, token_field, now) when is_binary(bytes) do
    with {:ok,
          %{
            "AccessKeyId" => key,
            "SecretAccessKey" => secret,
            ^token_field => token,
            "Expiration" => expires
          }} <- Jason.decode(bytes),
         true <- Enum.all?([key, secret, token, expires], &(is_binary(&1) and &1 != "")),
         {:ok, expiry, _offset} <- DateTime.from_iso8601(expires),
         true <- usable?(expiry, now) do
      {:ok, [access_key_id: key, secret_access_key: secret, token: token, region: "ca-central-1"],
       expiry}
    else
      _ -> :error
    end
  end

  def decode(_bytes, _token_field, _now), do: :error

  @doc "Whether credentials that expire at `expiry` can still sign a request at `now`."
  @spec usable?(DateTime.t(), DateTime.t()) :: boolean()
  def usable?(expiry, now), do: DateTime.diff(expiry, now) > @margin_seconds
end
