defmodule Business.MailAdapterTest do
  # The API client is a setting of the whole Swoosh application.
  use ExUnit.Case, async: false

  alias Business.MailAdapter

  defmodule Client do
    @moduledoc false
    @behaviour Swoosh.ApiClient

    @impl true
    def init, do: :ok

    @impl true
    def post(url, headers, body, _email) do
      send(self(), {:posted, IO.iodata_to_binary(url), headers, body})
      {:ok, 200, [], "<R><SendRawEmailResult><MessageId>1</MessageId></SendRawEmailResult></R>"}
    end
  end

  setup do
    original = Application.get_env(:swoosh, :api_client)
    on_exit(fn -> Application.put_env(:swoosh, :api_client, original) end)
    Application.put_env(:swoosh, :api_client, Client)

    email =
      Swoosh.Email.new(
        to: "visitor@example.com",
        from: "business@example.com",
        subject: "Sign in",
        text_body: "Link"
      )

    %{email: email}
  end

  test "signs mail to Canadian SES with this application's credentials", %{email: email} do
    credentials = [
      access_key_id: "synthetic-key",
      secret_access_key: "synthetic-secret",
      token: "synthetic-token",
      region: "ca-central-1"
    ]

    assert {:ok, _} = MailAdapter.deliver(email, credentials: fn -> {:ok, credentials} end)

    assert_received {:posted, "https://email.ca-central-1.amazonaws.com" <> _, headers, _body}
    headers = Map.new(headers, fn {name, value} -> {String.downcase(name), value} end)
    assert headers["x-amz-security-token"] == "synthetic-token"
    assert headers["authorization"] =~ "Credential=synthetic-key/"
  end

  test "sends nothing without credentials", %{email: email} do
    unavailable = {:error, :credentials_unavailable}
    assert MailAdapter.deliver(email, credentials: fn -> unavailable end) == unavailable
    refute_received {:posted, _, _, _}
  end
end
