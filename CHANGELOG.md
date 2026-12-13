# Changelog

## Unreleased

## 0.4.4

- Add optional final-response header validation to bounded sidecar retrieval, preserving caller media-type policy before body copying without weakening mandatory framing or integrity checks.

## 0.4.3

- Apply the shared HTTPS response-header policy to selected artifact downloads, rejecting unsupported framing and declared lengths inconsistent with the authenticated size before progress or signature validation.

## 0.4.2

- Reject MSI output paths that alias the WiX source before invoking WiX or creating staging files, preserving the caller's source.

- Document and regression-test the consumer transfer adapter compatibility contract, including signed-size bounds, read-only validators and structured error translation.

## 0.4.1

- Reject nonexistent or non-directory explicit GPG keyring paths before staging output or invoking the signing tool.

- Run independent exact-revision installation checks for library and regression-test changes as well as CLI changes; clarify the compatible version-1 exit code 3 contract.

- Normalize cancellation event readiness independently of synchronization value arity, including zero or multiple values.

## 0.4

- Extend the signed loopback TLS release fixture through Agent installation, health-probe rollback, authenticated raw recovery and verified removal.

- Add opt-in authenticated short-lived installation health probes to file and plain-directory Agent transactions, with rollback on nonzero exit or timeout and post-probe integrity verification.

- Add authenticated Agent plain-directory installation, removal and raw recovery with shared locks, expected old state and bounded tree verification.

- Add bounded plain-tree-v1 directory integrity digest/verification and Agent verify-directory command, rejecting links and unsupported filesystem entries.

- Add guarded raw single-file transaction recovery with explicit quiescence and authenticated expected survivor; refuse lifecycle and opposite-kind conflicts.

- Add authenticated unmanaged single-file install/removal with explicit quiescence and expected prior state, plus read-only update status in the Agent CLI.

- Expose staged Authenticode and DMG signing/notarization in machine mode, and report signing executable availability without inspecting credentials.

- Add bounded explicit-key Ed25519 envelope verification and preconfigured GPG detached signing to the machine CLI without accepting private key bytes or passphrases.

- Add a read-only Agent doctor command reporting per-builder executable availability and missing tools without running tools or exposing paths.

- Expose all 12 native installer/package builders through the Agent CLI with a unified capability registry, native-tool requirements and constrained positional arguments.

- Add capability-discovered structured archive construction with format/layout choices and explicit native tool and trusted-input requirements.

- Add opt-in newline-delimited Agent download progress events with flushed, single-writer output and a terminal JSON result; preserve ordinary JSON mode.

## 0.3

- Reject truncated declared-length metadata and sidecar responses; share framing checks and disable transparent HTTP content decoding.

- Add a versioned JSON CLI protocol for command discovery, artifact verification and download, bounded stdin requests and stable exit statuses.

- Honor valid HTTP Retry-After delays for eligible failed responses and propagate invalid or over-budget requests without retrying early.

- Add bounded streaming HTTPS file retrieval for sidecars without a signed size, explicit digest policy, framing checks and shared atomic staging.

- Add an opt-in bounded transfer retry policy with conservative structured-failure classification, capped exponential backoff, retry observation and cancellation.

- Accept a persistent cancellation event for artifact reception, download and bounded HTTPS fetch, with structured cancellation errors and staging cleanup.

- Expose structured transfer failures with stable reasons and optional HTTP status while retaining existing human-readable diagnostics and native/caller exceptions.

- Reject non-finite or otherwise invalid transfer timeouts before staging or network access, and measure body total deadlines with a monotonic clock.

- Expose a caller-configurable encoded manifest byte limit in the Ed25519 verifier, using the same default and early rejection as the generic envelope verifier.

- Add bounded HTTPS byte retrieval for small unverified metadata, with explicit size and finite deadline policies and no destination file.

- Add an origin-preserving release sibling URL helper for canonical HTTPS release paths, without inherited query credentials or fragments.

- Qualify the installed JSON CLI subprocess protocol and independently installed candidate API; consumer migration and real product upgrade qualification remain separate gates.

## 0.2

- Add MSIX, MSIX bundles, Pacman and portable archive construction, with CLI entry points and sized DMG support.
- Bound signed release envelopes before decoding.
- Add optional per-hop HTTPS connection and response-header deadlines, independent of body stall and total download limits.
- Add recoverable directory installation/removal, bounded direct-process health checks and synchronous update orchestration.
- Add persistent update intent and reconciliation, recorded recovery outcomes and shared lifecycle locking across file/directory installation, removal and recovery.
- Reject conflicting file/directory transactions, invalid sources and aliases before stopping an application for a journaled update.
- Exercise the combined signed-update flow from manifest authentication and selection through artifact validation, rollback and restart reconciliation.
- Qualify native DEB, RPM, NSIS, MSI, MSIX, DMG and PKG artifacts; correct empty writable DMG creation on macOS.
- Extend independent consumer checks with pinned candidate installation and all current packaging commands.
- Automate version-triggered source releases behind cross-platform source, native and exact-revision catalog qualification.
- Document consumer migration and release acceptance gates; product-level adoption and signed upgrade qualification remain outstanding.
- Add recoverable single-file uninstallation with explicit commit state and shared installation locking.
- Expose per-download explicit HTTPS CA trust in the CLI with mandatory hostname verification and TLS regression tests.

## 0.1

- Add native package builders for DEB, RPM, AppImage, Flatpak, Snap, MSI, NSIS, DMG and component PKG.
- Add GPG detached signing, Windows Authenticode signing and macOS DMG signing/notarization orchestration.
- Add update channel and release/artifact eligibility selection.
- Add independent `raco waybill` commands for verification, bounded HTTPS download and all nine native package construction targets.
- Add shared Linux metadata and installer license helpers.
- Retain caller-owned runtime staging, trust policy and package-manager update ownership.
- Add Ed25519 release-manifest envelope verification and recoverable single-file installation transactions.
- Application-directory transactions, additional package formats and framework protocol integration remain separate workstreams.

- Initialize the Racket package layout, bilingual README, Scribble manual,
  and cross-platform CI.
- Record the planned shared update artifact boundary and integration scope.

- Add bounded artifact reception, SHA-256 verification, caller validation, HTTPS transport, and caller-owned staging cleanup.
- Publish the package to the Racket package catalog.
