# Quality checks

Run `mix deps.get` to install development tools.
Run `mix precommit` before committing changes.
Use the exact Elixir and OTP versions in `.tool-versions`.

Security checks run before compilation so Hex tasks remain available.
The checks stop on the first failure:

- Formatting must match `mix format --check-formatted`.
- Test compilation treats warnings as errors.
- The lockfile must contain no unused dependencies.
- Tests must pass with at least 90% line coverage.
- Credo runs in strict mode.
- Dialyzer checks types and caches PLTs in `priv/plts/`.
- MixAudit checks known dependency vulnerabilities.
- Hex checks retired packages.
- Sobelow checks Phoenix security, including low-confidence findings.
- ExDoc builds this guide and API documentation with warnings as errors.

Run each reported command separately to investigate failures.
Run `mix quality.security` to repeat the security checks.
Run `mix hex.outdated --all` to inspect available dependency upgrades.
Upgrade visibility is advisory in CI; it does not approve an upgrade.

The first Dialyzer run builds a cache and takes longer.
CI caches PLTs separately for each `.tool-versions` toolchain.
Development tools are excluded from production dependencies.
Use Mox for gateway behaviours when a test needs an external boundary mock.

Review `send_after` calls in LiveViews before completing changes.
A repeating timer must not re-read data; subscribe to change events instead.
One-shot expiry and debounce timers are permitted.
Review changed interfaces in both light and dark modes.

Do not suppress findings or lower the coverage threshold to pass a check.
Resolve findings before treating the application as ready for release.

## Reviewed security boundaries

Sobelow scans all source files. Function-level comments identify these reviewed
boundaries; the scanner honours those comments with `skip: true`.

- The website reader uses fixed application paths.
- The credential reader uses an operator-configured path and rejects invalid or
  expired credentials. No browser request selects that path. The credentials
  endpoint is also operator configuration, and only plain HTTP to a literal
  loopback address is accepted.
- The legacy import reads a file selected through trusted release access.
- Page and enquiry responses come from the validated HEEx renderer. Tests check
  escaping and rejection of incompatible scenes.
- Media responses allow raster image MIME types only and set `nosniff`. Tests
  reject traversal keys, executable MIME types, and invalid preview signatures.

Browser responses forbid inline scripts and external executable resources.
Theme preferences run in the compiled JavaScript bundle. Inline styles remain
allowed for generated theme tokens and LiveView styling. Production redirects
HTTP browser requests to HTTPS behind the trusted TLS edge. Private localhost
readiness checks remain available without a redirect.

## Ongoing enforcement

CI runs the required quality checks on pushes to main, pull requests, and each
Monday. Scheduled checks can detect newly disclosed dependency vulnerabilities
without a source change. Dependency update reports are informational;
vulnerability
and security checks are required. A failed quality job blocks image publication.
Pull requests and scheduled runs cannot publish images or deploy.

Starter pushes and manual runs in `Mojility/bedrock-system-template` also invoke
`Mojility/bedrock/.github/workflows/integration.yml@main` with inherited secrets.
The integration call explicitly grants `contents: read` and `id-token: write`
for the producer's requested permissions; workflow defaults and the existing
image job's grant remain unchanged. The regression compares every producer
job's effective permissions against that grant; job declarations replace
workflow defaults and omitted permissions become `none`. The byte-identical
producer fixture comes from Bedrock commit
`78767528c45c0d9412c4cbc90d395c724ed1c5ee`; refresh it deliberately when
reviewing future producer changes. Conditional steps do not remove permission
requirements from reusable workflow validation.
Starter image publication requires successful quality, release acceptance and
platform integration. Generated customer repositories skip platform integration;
their image publication still requires quality and release acceptance, without
platform source keys. The workflow contract tests exercise both repository
contexts and failed, cancelled and skipped dependency results locally. GitHub
execution remains a separate verification step.

Run `mix precommit` before committing. A passing check applies to the tested
revision; it does not prove untested behavior, replace code review, or make
future
changes safe automatically. Keep the 90% coverage minimum and strict checks when
changing tooling. Review any new security exception in context and add
regression
tests for its safety boundary. Development uses trunk-based commits on `main`;
mandatory PR approval and branch protection are not part of this workflow.
Local precommit and blocking release CI enforce the chosen quality process.
CI changes take effect only after they are pushed. Release toggles remain
an explicit deferred prelaunch decision.
