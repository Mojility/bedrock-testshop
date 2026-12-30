# Changelog

## [Unreleased]

### Added

- A version tag such as `v1.0.0` publishes a native ARM64 release as a GitHub
  Release, after tests (`.github/workflows/release.yml`). Roost can run it. It
  goes live only when a person chooses it there.
- Private photographs and mail can use the standard AWS container credentials
  endpoint (`AWS_CONTAINER_CREDENTIALS_FULL_URI` and
  `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`) on a loopback address. Credentials
  are kept until 30 seconds before they expire. `AWS_CREDENTIALS_FILE` continues to
  work and is used when the endpoint is not set, so this version also runs on the
  earlier host.
- `AWS_S3_BUCKET` names the media bucket when `MEDIA_BUCKET` is not set.

### Security

- All dependencies are at their current releases. This closes the published
  advisories for Bandit, DBConnection, Decimal, Ecto, ExAws, HPAX, IDNA, Mint,
  Phoenix, Phoenix HTML, Phoenix LiveView, Plug, Plug.Crypto, Postgrex and
  YamlElixir. Plug 1.21 also lowers the default JSON request body limit from 8 MB
  to 1 MB; website preview requests were already limited to 512 KiB.

### Changed

- The toolchain is Elixir 1.20.5 on Erlang/OTP 29.2, and the image builds on
  Debian trixie-20261218.

### Fixed

- Tailwind 0.5.3 fixes `mix assets.setup`. Earlier versions refused GitHub's
  certificate chain (`max_path_length_reached`), so a build without a cached
  Tailwind failed.
- Public customer CI no longer resolves a private platform reusable workflow.
  Starter publication remains gated by shared platform validation in a load-safe,
  starter-only workflow declared in `.bedrock/starter-only.json`.

- Unpublished systems accept validated, CSRF-protected enquiries, so a fresh
  workshop passes the same lead, asset and staff checks as a published site.
- The holding form retains invalid input, associates errors and contact help, and
  focuses the first invalid field using the shared controls in both themes.
- Smoke failures report a bounded check name without exception messages or records.
