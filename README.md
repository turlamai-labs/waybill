# Waybill

**English** · [简体中文](README.zh-CN.md)

Waybill is a framework-neutral Racket library and CLI for packaging, signing and distributing software artifacts. Rivet and Glaze are its first integration targets.

## Status

The current source includes native package and archive builders, signing orchestration, authenticated release-envelope verification, update selection, bounded HTTPS transfer and recoverable file/directory installation and removal. Journaled updates coordinate shutdown, health checks, restart and explicit recovery. Rivet and Glaze are integration targets; consumer migration is not yet qualified. Native tools and credentials are supplied by callers.

See the [architecture](docs/architecture.md) and [release acceptance gates](docs/release-acceptance.md).

## Install

Install from the catalog (check the installed revision before relying on newly merged features):

```sh
raco pkg install waybill
```

## Packaging and CLI

Native builders operate on caller-prepared payloads or manifests: DEB, RPM, AppImage, Flatpak, Snap, Pacman, MSI, NSIS, MSIX, MSIX bundles, DMG and component PKG, plus portable archives. Frameworks retain runtime staging and application metadata; native package managers retain managed update ownership.

`raco waybill --help` lists verification, download and all 13 packaging and archive construction commands. The corresponding library APIs live under `waybill/packaging/`.

### Agent CLI

`raco waybill --json capabilities` discovers versioned machine-readable commands. `--json verify` and `--json download` use the existing positional arguments; `--json request` reads a bounded JSON request from standard input. JSON mode emits one result object, stable error codes and documented exit statuses without exposing raw native diagnostics. Use `--json-events` instead of `--json` for newline-delimited download progress and a terminal result. Ordinary JSON mode remains single-object. `--json build-archive ROOT DESTINATION FORMAT LAYOUT` supports structured archive construction with caller-provisioned native tar/zip and trusted inputs. All 12 native package builders also accept `--json` or `--json-events` with the existing positional arguments; discovery includes tool requirements and constrained choices. Human-readable commands are unchanged. Run `raco waybill --json doctor` for read-only executable discovery and per-format/strategy missing-tool reports; it does not run tools or certify build readiness. `--json verify-envelope ENVELOPE KEY_ID PUBLIC_KEY_FILE MAX_BYTES` authenticates an Ed25519 envelope against an explicit 32-byte public key; `--json sign-gpg ARTIFACT DESTINATION KEY [--homedir DIRECTORY]` uses preconfigured GPG signing credentials without accepting passphrases or private-key bytes. `--json sign-authenticode` and `--json sign-notarize-dmg` use preconfigured certificate-store or keychain identities and existing staged native verification; doctor also reports signing executable availability, not credential readiness. Machine-mode unmanaged single-file installation and removal require authenticated size/digest values and explicit quiescence; replacement also requires the previous file's size/digest. `--json update-status DESTINATION` inspects pending lifecycle and transaction markers without recovery. `--json recover-file DESTINATION quiescent absent` or `quiescent SIZE SHA256` checks the predicted surviving state before raw file recovery; journaled lifecycle recovery remains product-owned. `--json verify-directory ROOT SHA256 MAX_BYTES` checks a bounded plain-tree-v1 digest covering names, directories, regular-file content and basic mode bits; it rejects links and special files and is not full bundle authentication. Machine-mode `install-directory`, `uninstall-directory` and `recover-directory` use authenticated plain-tree-v1 digests, explicit quiescence, and the shared transaction lock; install consumes a prepared sibling directory after validation. Both install commands optionally run a caller-owned authenticated short-lived health probe before commit using `--probe EXECUTABLE SIZE SHA256 TIMEOUT_SECONDS [ARG ...]`. See [Agent CLI protocol](docs/agent-cli.md).

## API

`download-artifact!` fetches an artifact over HTTPS; `receive-artifact!` consumes a caller-owned input port; `verify-artifact!` checks an existing file. Callers authenticate metadata (using `waybill/manifest/ed25519` where compatible) and supply the size, SHA-256 and optional signature validation callback. Returning `#f` or raising rejects the artifact. The destination is replaced only after validation. HTTPS artifact downloads reject ambiguous or unsupported response headers and require any declared Content-Length to match the authenticated size before body callbacks; the actual size and digest are still verified. For private HTTPS endpoints, pass `#:trusted-ca-file` to the library or append `--ca-file PEM_FILE` to `raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES`. The explicit PEM roots replace the default trust roots for that download; certificate and hostname verification remain mandatory. HTTPS downloads also support optional `#:connect-timeout-seconds` for each connection and response-header phase (default `#f`), independent of body stall and total deadlines. Stall timeouts must be finite positive seconds; total timeouts must be finite positive seconds or `#f`. Invalid limits are rejected before staging or network access. See [timeout behavior](docs/https-connection-deadline.md). See `waybill/channel` and `waybill/selection` for release eligibility and artifact selection. The caller authenticates feed metadata before selection.

`verify-ed25519-envelope` and `verify-signed-envelope` accept `#:maximum-bytes` (a positive exact integer, default 4 MiB) for the complete encoded manifest envelope. Oversized input is rejected before key resolution, signature verification or payload parsing; the caller owns the input port and its I/O deadlines.

### Transfer failures

Waybill's deliberate transfer failures expose stable operation, reason and optional HTTP status fields through `exn:fail:waybill:transfer?` and its accessors. Existing diagnostic messages and `exn:fail?` handlers remain compatible. Native TLS, filesystem and caller callback exceptions are not reclassified. See [transfer errors](docs/transfer-errors.md) before implementing retries.

All four receive/download/fetch entry points and the opt-in retry wrapper accept `#:cancel-evt` (default `#f`); use a persistent ready event such as `semaphore-peek-evt`. Observed cancellation raises a structured `cancelled` failure and prevents publication. See [cancellation semantics](docs/transfer-cancellation.md).

`call-with-transfer-retry` is an opt-in wrapper for fresh, repeatable bounded transfers. It limits attempts, caps exponential backoff, accepts a cancellation event, and retries only structured timeouts and selected HTTP statuses (408, 502, 504; 429/503 with valid Retry-After). Server delays exceeding the cap are not shortened. See [retry policy](docs/transfer-retry.md).

### Bounded metadata fetch

`fetch-https-bytes` retrieves small metadata as immutable bytes, with a required `#:maximum-bytes` and finite connection, body-stall and total timeouts. HTTPS and hostname verification apply at every redirect. Declared response lengths are checked against the byte cap and actual streamed length, and ambiguous or unsupported encodings are rejected. Returned bytes are not an authenticated manifest: verify signatures and parse separately. See [bounded metadata fetch](docs/bounded-metadata-fetch.md).

`fetch-https-file!` streams bounded sidecar files to a private staging directory and publishes only after framing, optional trusted SHA-256 and caller validation checks. Use optional `#:validate-headers` for product-specific response-header policy before body copying. Supply `#:sha256` explicitly (`#f` for unverified metadata). This is not a substitute for authenticated artifact download. See [bounded file retrieval](docs/bounded-file-fetch.md).

### Unmanaged installation and updates

| Module | Entry points |
| --- | --- |
| `waybill/install/transaction` | `install-file!`, `uninstall-file!`, `recover-file-install!` |
| `waybill/install/directory` | `install-directory!`, `uninstall-directory!`, `recover-directory-install!` |
| `waybill/install/process` | `run-health-check!` |
| `waybill/install/update` | `apply-file-update!`, `apply-directory-update!` |
| `waybill/install/journaled-update` | `apply-journaled-file-update!`, `apply-journaled-directory-update!`, `pending-update-phase`, `recover-journaled-update!` |

The caller owns trust, process control, authenticated version checks and a trusted parent directory. Directory installs consume a prepared sibling directory. All cooperating operations share a persistent lock; journaled updates reject invalid or conflicting raw transaction states before stopping the application. Recover unfinished journaled updates before invoking raw installers. Native package managers retain update and uninstall ownership. See [health probes](docs/process-health-check.md), [lifecycle orchestration](docs/update-lifecycle.md) and [persistent recovery](docs/persistent-update-intent.md). These transactions handle process interruption, not power-loss durability.

### Release sibling URLs

`waybill/release-url` provides `release-sibling-url` for deriving an HTTPS sidecar URL from a caller-approved release file URL and a single unreserved filename. It retains the parsed origin and directory, discards query and fragment, and rejects ambiguous path components. It does not authenticate metadata or restrict subsequent redirects. See [release sibling URLs](docs/release-sibling-url.md).

## Develop from source

Clone this repository and run these commands from its root:

```sh
raco pkg install --auto --no-docs --name waybill --link "$PWD"
raco test -p waybill
raco setup --doc-index --check-pkg-deps --pkgs waybill
```

CI tests Linux, macOS and Windows with Racket 9.0 and 9.3. Real DEB, RPM, NSIS, MSI, MSIX, DMG and PKG artifact fixtures supplement library tests. Artifact inspection is not proof of installed-product upgrade, signing or notarization compatibility. See [Contributing](CONTRIBUTING.md) and the [security policy](SECURITY.md) for reporting paths.

## License

[MIT](LICENSE).
