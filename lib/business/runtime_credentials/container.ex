defmodule Business.RuntimeCredentials.Container do
  @moduledoc """
  Reads the standard AWS container credentials endpoint on this host.

  The answer is kept in memory until shortly before it expires, as AWS SDKs do,
  so that a page of photographs does not make one request for each photograph.
  A failed or refused request is never kept, and expired credentials are never
  returned in its place.

  Only plain HTTP to a literal loopback address is accepted. The authorization
  token and the credentials therefore never leave the host, and no name lookup
  or redirect can send them elsewhere.
  """

  alias Business.RuntimeCredentials

  @type settings :: %{uri: String.t(), token_file: String.t() | nil}

  @doc "Returns the kept credentials while they are valid at `now`, or asks the endpoint."
  @spec read(settings(), DateTime.t(), (String.t() -> term()), (keyword() -> term())) ::
          {:ok, RuntimeCredentials.credentials()} | :error
  def read(settings, now, read_file, request) do
    case :persistent_term.get({__MODULE__, settings}, nil) do
      {credentials, expiry} ->
        if RuntimeCredentials.usable?(expiry, now),
          do: {:ok, credentials},
          else: fetch(settings, now, read_file, request)

      nil ->
        fetch(settings, now, read_file, request)
    end
  end

  defp fetch(%{uri: uri, token_file: token_file} = settings, now, read_file, request) do
    with true <- loopback?(uri),
         true <- is_binary(token_file),
         {:ok, token} <- read_file.(token_file),
         {:ok, header} <- authorization(token),
         {:ok, %{status: 200, body: body}} <- request.(request_options(uri, header)),
         {:ok, credentials, expiry} <- RuntimeCredentials.decode(body, "Token", now) do
      # Replaced about once in the life of the credentials, and read on each use.
      :persistent_term.put({__MODULE__, settings}, {credentials, expiry})
      {:ok, credentials}
    else
      _ -> :error
    end
  end

  defp loopback?(uri) do
    with {:ok, %URI{scheme: "http", userinfo: nil, host: host}} when is_binary(host) <-
           URI.new(uri),
         {:ok, address} <- :inet.parse_strict_address(String.to_charlist(host)) do
      match?({127, _, _, _}, address) or address == {0, 0, 0, 0, 0, 0, 0, 1}
    else
      _ -> false
    end
  end

  # The token is one header value. A line break or a space in it is not a token.
  defp authorization(token) do
    token = String.trim_trailing(token, "\n")
    if token =~ ~r/\A[!-~]+\z/, do: {:ok, token}, else: :error
  end

  # No retry logging or redirects: the token and error bodies stay in memory.
  defp request_options(uri, token) do
    [
      url: uri,
      headers: [{"authorization", token}],
      redirect: false,
      retry: false,
      decode_body: false,
      receive_timeout: 2_000,
      connect_options: [timeout: 1_000]
    ]
  end
end
