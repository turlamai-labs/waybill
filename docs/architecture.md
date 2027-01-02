# Architecture

Waybill is a standalone GUI-neutral software distribution library and CLI.
Rivet, Glaze and ordinary applications consume it independently. This
target architecture follows [#5](https://github.com/turlamai-labs/waybill/issues/5);
the initial transfer slice in #1 remains independently deliverable.

## Ownership

| Owner | Responsibility |
| --- | --- |
| Keel | Framework-neutral manifest and artifact data models. |
| Ed25519 | Cryptographic primitives; no product key ownership. |
| Waybill | Packaging already-built payloads; signing/notarization orchestration; release metadata and authenticated selection; bounded transfer; transactional installation, removal, restart and recovery. |
| Rivet and Glaze | Application compilation, runtime staging, framework APIs, UI and compatibility adapters. |
| Products | Release/channel/rollout policy, trust roots, credentials, update UX and platform identity configuration. |

## Workstreams and acceptance gates

- Transfer: finish #1 and current adapter PRs; verify HTTPS redirects, deadlines,
  cancellation, digest/size and caller validation before atomic placement.
- Packaging: inventory existing builders; extract payload-to-installer
  functions and platform adapters without changing MSI UpgradeCode, bundle
  identifiers or Linux package identities. Test clean install and upgrade.
- Signing and release: reuse Keel models and existing cryptographic libraries;
  keep exact signed bytes and existing feed formats compatible. Credentials
  are supplied by callers, never stored or logged by Waybill.
- Update selection: share version, channel, platform, flavor and rollout
  evaluation while keeping product policy explicit. Authenticate before selection.
- Installation: share transaction journal and recovery primitives, separating
  privileged native operations from orchestration. Test interruptions,
  rollback, restart failure and idempotent recovery.
- CLI: expose the same library operations for independent consumers; no
  dependency on either framework and no GUI requirements.

Each workstream can proceed on a separate branch against reviewed contracts.
Use pinned Waybill revisions during integration tests and released package
versions for products. Keep existing public APIs and legacy readers during
migration. Remove duplicate implementations only after parity evidence.

## First implementation

Use the current Rivet download path as the reference. Compare it against
Glaze's path and preserve each caller's observable behavior, especially
Glaze's artifact-signature policy. Design the shared entry point around a
selected artifact so legacy signed-feed formats and key configuration stay
at the caller boundary.

Validate size and digest mismatches, cancellation, stalled transfers, and
cleanup with deterministic tests. Add integration fixtures for each
framework's existing feed and artifact rules before adopting the package in
either framework. Signed upgrade, restart and recovery evidence belongs to
the product rollout.


The earlier December 1 ownership baseline is superseded for future
workstreams by #5, not by an immediate breaking API or feed change.
