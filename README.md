# TestShop

The business system for TestShop: a Phoenix application in its own
repository, with its own database, deployable on its own.

This repository was generated and is maintained by
[Bedrock](https://mybedrock.ca), a product of Mojility Inc. Bedrock's
generators belong to Mojility; everything they produced here belongs to
TestShop (see `LICENSE`). Nothing in this repository depends on
Bedrock at build time or at run time. A competent Elixir team can pick it
up cold, and this README is written for one.

`SYSTEM.md` says what the system contains and where its data lives. It is
kept current by the same generators that change the code.

For product, architecture, independent operation, and evidence gaps, read the
[documentation index](docs/README.md).

## What you need

- The Elixir and Erlang/OTP versions in `.tool-versions` (CI uses exactly
  these; `asdf` or `mise` can install them)
- PostgreSQL at the major version in `.tool-versions`, reachable as `postgres`/`postgres` on
  `localhost` for development and test (change `config/dev.exs` and
  `config/test.exs` if yours differs)
- Docker, to build the production image

## Run it locally

The quickest way, with Docker and no Elixir installed:

```sh
docker compose up --build   # http://localhost:4000 (APP_PORT=4001 to change)
docker compose logs -f app  # sign-in links are printed here
```

With Elixir installed, for development:

```sh
mix setup          # deps, database, assets
mix phx.server     # http://localhost:4000
```

The dev and test config expect a Postgres role `postgres` with password
`postgres` on localhost, or whatever `PGUSER`, `PGPASSWORD`, and `PGHOST`
say. Postgres from Homebrew on macOS has no `postgres` role; run
`createuser -s postgres` once, or `export PGUSER=$USER PGPASSWORD=`.

Sign-in is passwordless and staff access is invitation-only. For local
setup, call `Business.Accounts.Staff.bootstrap_owner("owner@example.com")` in
`iex -S mix`. Request a login link at `/users/log-in`. Development email
lands in `/dev/mailbox`. See `BUSINESS.md` for deployment and lead transfer.

## Run the tests

```sh
mix test
```

Run `mix precommit` before every commit. It checks formatting, compilation,
coverage, Credo, types, security, and documentation. CI runs the same checks
as separate steps so each result remains visible. See [quality
checks](guides/quality.md).

## Build the image

```sh
docker build -t business .
```

The image runs pending migrations and then starts the server
(`rel/overlays/bin/entrypoint.sh`). A migration that fails stops the
container, so a broken schema is never served.

## Environment variables

The release reads these at start (`config/runtime.exs`):

| Variable                 | Required           | Meaning                                                                             |
| ------------------------ | ------------------ | ----------------------------------------------------------------------------------- |
| `DATABASE_URL`           | yes                | `ecto://user:password@host:5432/database`. The connection uses TLS.                 |
| `DATABASE_CA_CERT_PATH`  | no                 | Optional trusted CA PEM; the bundled Canadian RDS roots are the default.            |
| `DATABASE_SSL`           | no                 | `false` disables TLS for local Postgres; hosted databases keep the default.         |
| `SECRET_KEY_BASE`        | yes                | Signs cookies and tokens. Generate one with `mix phx.gen.secret`.                   |
| `PHX_HOST`               | yes                | The hostname the system is served at, for links in pages and email.                 |
| `PORT`                   | no                 | HTTP port the server listens on. Default `4000`.                                    |
| `MAIL_FROM`              | no                 | Sender address for email, optionally `Name <address>`. Default `noreply@$PHX_HOST`. |
| `AWS_REGION`             | no                 | Region for Amazon SES. Default `ca-central-1`.                                      |
| `BUSINESS_NAME`          | no                 | Overrides the business's name from `priv/business.json` or legacy configuration.    |
| `MEDIA_BUCKET`           | for photos         | This customer's private Canadian S3 bucket. `AWS_S3_BUCKET` is used when this is not set. |
| `AWS_CONTAINER_CREDENTIALS_FULL_URI`, `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE` | hosted | Standard AWS container credentials: an endpoint on a literal loopback address over HTTP, and the file with its token. |
| `AWS_CREDENTIALS_FILE`   | hosted, without the endpoint | Read-only, atomically renewed customer AWS credentials.                   |
| `TRUSTED_PROXY_IPS`      | behind a proxy     | Comma-separated trusted proxy peer addresses.                                       |
| `WEBSITE_PREVIEW_SECRET` | for remote preview | Separate machine credential, at least 32 bytes.                                     |
| `LEAD_NOTIFICATIONS`     | no                 | Set `false` for isolated rehearsals.                                                |
| `POOL_SIZE`              | no                 | Database connection pool size. Default `10`.                                        |

`SHOP_NAME` is the older spelling of `BUSINESS_NAME`. A deployment that still
sets only `SHOP_NAME` keeps working; when both are set, `BUSINESS_NAME` wins.

New generators must JSON-encode the business name as the string `name` in
`priv/business.json`, for example `{"name":"Électricité du Nord"}`. This optional
file is authored system identity data and is included in releases; it is separate
from published website outputs. Never substitute a name into Elixir or HEEx.
Startup resolves `BUSINESS_NAME`, then `SHOP_NAME`, then this file, then
`config :business, :business_name` (the stock fallback is `Business`). An explicitly
empty environment value still wins. Existing systems with baked configuration
and no file continue to work. A present malformed file or non-string `name`
fails startup unless an environment override wins; only an absent file falls back.
Changes take effect on restart. Names are escaped by their output consumers.

`python3 scripts/qualify_business_name.py --port 0` proves this input through
formatting, compilation and real synthetic HTTP responses, including 120-character
names and legacy overrides. It uses a unique disposable database and disables
outbound mail through the test configuration. The current Bedrock producer still
requires the change recorded in [owner journey findings](docs/owner-journey-findings.md).

Hosted media and mail use renewable customer-scoped credentials. When
`AWS_CONTAINER_CREDENTIALS_FULL_URI` is set, they come from that endpoint and are
kept in memory until 30 seconds before they expire. Otherwise they come from
`AWS_CREDENTIALS_FILE`, a read-only file that the host renews. A failed source
never falls back to the other one. Both uses need permission: reading the media
bucket, and sending mail through SES. Standalone mail can
use the application's instance role; hosted containers receive no host metadata
or fleet permissions. Runtime configuration refuses any AWS region other than
ca-central-1. SES sandbox restrictions must be resolved in Canada.

## Deploy it on your own

`infra/standalone.yaml` is a CloudFormation template that stands the whole
system up in a fresh AWS account in ca-central-1: network, database,
container registry, one instance running the image behind Caddy with a
Let's Encrypt certificate, and an optional DNS record. `infra/README.md`
walks through it and explains how this standalone rendering relates to the
hosted one Bedrock runs. The code is identical in both.

## Continuous integration

`.github/workflows/build.yml` runs the quality checks against a PostgreSQL
service on every push to `main`, builds an ARM64 Docker image, and pushes its
immutable commit tag to
an Amazon ECR repository. Pushing needs two repository variables:

- `AWS_ROLE_ARN`: an IAM role GitHub assumes through OIDC (no long-lived
  keys). The standalone template can create it.
- `ECR_REPOSITORY`: the name of the ECR repository to push to.

Without `AWS_ROLE_ARN`, the workflow still checks and builds; it skips the
push and says so in the run summary.

## Publish a version for Roost

Push a tag such as `v1.0.0`. `.github/workflows/release.yml` tests the tagged
source, builds a native ARM64 release without a container, and publishes it as a
GitHub Release with the files that Roost reads. Give the tag a hyphen, such as
`v1.1.0-rc.1`, for a pre-release. In Roost, open this system and look under
**Versions**. A published version changes nothing until a person chooses it there.
Publish a new version instead of replacing the files of an old one.

## Layout

```text
lib/business/      business logic (contexts, schemas), no web dependencies
lib/business_web/  the web layer: router, LiveViews, controllers, components
config/            compile-time and runtime configuration
priv/repo/         migrations and seeds
test/              the test suite; CI refuses a change that breaks it
rel/               release overlays, including the container entrypoint
infra/             the standalone CloudFormation template
```
