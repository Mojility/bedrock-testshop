defmodule Business.MailAdapter do
  @moduledoc "SES using this application's renewable credentials, in Canada only."
  use Swoosh.Adapter, required_config: []

  alias Swoosh.Adapters.AmazonSES

  def deliver(email, config) do
    credentials = Keyword.get(config, :credentials, &Business.RuntimeCredentials.read/0)

    with {:ok, credentials} <- credentials.() do
      email = Swoosh.Email.put_provider_option(email, :security_token, credentials[:token])

      AmazonSES.deliver(email,
        access_key: credentials[:access_key_id],
        secret: credentials[:secret_access_key],
        region: "ca-central-1"
      )
    end
  end
end
