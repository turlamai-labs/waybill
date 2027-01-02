# Release and consumer acceptance

Waybill package publication, native artifact qualification, and consumer
adoption are separate gates. A passing source-package test must not be
described as a completed product upgrade.

## Source package gate

At the exact candidate commit:

- Pass all six Racket 9.0/9.3 Linux, macOS and Windows CI jobs.
- Pass documentation rendering and dependency checks.
- Pass the independent consumer smoke workflow: the candidate jobs install
  the exact pushed commit directly from Git and verify the installed package
  checksum, while separate catalog jobs check the public catalog origin.
  Manual dispatch accepts a full commit SHA for candidate-only checks or
  an empty input for catalog-only checks. Scheduled runs test the catalog.
  Same-repository pull requests changing the workflow, package metadata,
  library, CLI or regression tests run candidate-only checks against the
  PR head commit, before merge. Both origins install
  into user scope without checking out the repository. The candidate
  checksum is read from the documented package database API.
- Pass native package qualification where applicable. DEB, RPM, NSIS,
  MSI, MSIX, DMG and PKG fixtures check artifacts, not installed products.
- Verify README, manual, changelog, version and tag agree. Do not advertise
  capabilities still confined to unmerged pull requests.
- Confirm the package catalog source and GitHub release resolve to the
  intended revision. Record the tested commit, package version and links
  to actual CI results before publishing.

## Framework adoption baseline (2026-12-04)

The inspected consumer revisions are:

| Consumer | Revision | Existing ownership |
| --- | --- | --- |
| Glaze | `629cf39777a9aefdc89ec745051ae7637e36a7ce` | `glaze/update.rkt`, `glaze/private/windows-installer.rkt`, `glaze/private/linux-package.rkt` |
| Rivet | `84f138947f1caa76c660feb924919c1c90f0d19c` | `rivet/distribution/updater.rkt`, `rivet-cli/installer.rkt`, `rivet-cli/linux-native-package.rkt` |

Neither inspected package manifest declares a Waybill dependency, and
both inspected updater modules still implement their own update logic.
These observations establish a migration baseline, not evidence that
another branch has or has not adopted Waybill.

### First migration: artifact transfer

1. In each consumer, pin the tested Waybill revision for integration CI.
   Do not treat an unpinned catalog main branch as reproducible.
2. Preserve existing public structures and caller-visible error behavior;
   keep original-byte manifest verification and product trust policy in
   the existing adapter until feed-format parity is demonstrated.
3. Replace the bounded artifact-transfer implementation with Waybill
   behind that adapter. Preserve Rivet progress reporting, connect/idle
   deadlines and sibling-asset semantics; do not silently change accepted
   URL policy, redirect handling, or error reporting. Preserve Glaze's
   artifact-signature validation and reject a missing required signature.
4. Exercise the original consumer regression suites and differential
   fixtures: size mismatch, SHA-256 mismatch, signature rejection, stalled
   input, cancellation, redirects, existing destination preservation and
   successful publication.
5. After parity, declare a compatible published Waybill version and
   remove redundant implementation only in the consumer's reviewed PR.

Relevant consumer fixtures include Glaze's
`glaze-test/update-download-flow-test.rkt` and `glaze-test/update-test.rkt`,
and Rivet's `rivet/tests/update-components.rkt` and
`rivet/tests/platform-update-adapter.rkt`.

### Packaging and installation

Preserve existing package identifiers, MSI UpgradeCode, bundle identifiers,
artifact naming and native installer update ownership. Frameworks continue
to stage their runtime and generate product-specific manifests or scripts.
Signed release metadata, credentials and channel/rollout policy remain
caller-owned.

Do not replace Rivet's persistent install journal with Waybill's synchronous
lifecycle helper: the contracts differ. First demonstrate durable recovery
parity for all previously supported interruption and rollback phases. Glaze
must also retain its existing public install-plan behavior.

For each supported product/platform pair, verify clean installation,
upgrade from an actual previous release, process exit and restart,
failed-health rollback, interrupted update recovery and uninstall where
applicable. Native managed installers use their native update/uninstall
mechanisms. Product-specific signing, notarization and runtime behavior
require the appropriate credentials and platform test environments.

## Release evidence

For each gate record the candidate commit, platform, toolchain version,
command or workflow link, and pass/fail result. Explicitly mark tests not
run, skipped, or requiring credentials. Do not equate a queued check with
success or publish a stable release on the strength of artifact inspection
alone when installation compatibility remains part of the stated release
contract.

## 0.2 candidate preparation

The package version is `0.2` (Racket package versions omit a trailing
zero component); the proposed SemVer release tag is `v0.2.0`. The candidate
includes merged PRs #60–63: exact-revision consumer installation, explicit
connection deadlines, composed signed-update tests and journal preflight.
The individual PR checks passed; the combined release commit still requires
all gates above. The version-preparation PR is not a published release.
After the exact final commit is qualified, create a release tag pointing to
that commit, verify the catalog's actual revision and record the release URL.
Do not claim Glaze/Rivet migration or real product installation/upgrade
qualification on the strength of these source-package checks.

## 0.3 candidate preparation

The proposed package version is 0.3 and the proposed release tag is
v0.3.0. The source candidate includes bounded metadata and file retrieval,
structured transfer failures, cancellation, opt-in retries honoring
Retry-After, and the version 1 Agent JSON CLI for capabilities, verify
and download. These additions do not establish consumer feed-format,
installation or signing parity.

Keep the version change on a preparation branch until #71–75 are
qualified and merged. A stacked version PR may run candidate checks
before those dependencies merge, but must not be merged prematurely.
Retarget it to main after the dependency chain is merged and verify
that the final merge candidate matches the qualified tree. Run the
source matrix, independent candidate installation, installed CLI
subprocess tests and Windows native qualification on the version PR.
The version PR is not publication. On merge, the automatic
release workflow repeats the full exact-commit gates, including
catalog checksum matching, before creating the stable tag and release.
Do not publish a tag manually to bypass queued or failed checks.

The 0.3 installed API acceptance check explicitly imports the new
transfer, retry, URL and envelope interfaces. The existing test suite
also exercises the real installed raco JSON process contract. When the
OpenSSL CLI is available, a loopback TLS fixture additionally composes
503 Retry-After recovery, original-byte Ed25519 manifest authentication,
release eligibility and selection, sibling signature retrieval, artifact
SHA-256 and signature validation, and destination preservation on
signature rejection. This is synthetic release-flow coverage, not proof
of a real product upgrade or consumer compatibility. Retain
the older general smoke checks for historical manual candidate runs
and catalog-only runs where the catalog can temporarily lag main.

## Automatic source releases

The Release workflow runs on main pushes changing package or release
metadata, daily retries, and explicit main-only dispatch. A read-only
preflight validates the canonical package version, SemVer release version,
changelog section and existing tag/release status. An existing published
version is never retagged. A tag without a release is resumable only at
its exact original commit.

For a new version the workflow invokes the same reusable source CI,
Windows native qualification, and independent catalog/candidate jobs.
The release-specific catalog jobs require the installed package checksum
also to equal the candidate SHA. If the catalog is stale the release gate
fails closed; the next scheduled run retries against main. No catalog
credentials or source registration changes are needed for the existing
catalog source; verify its actual checksum rather than assuming freshness.

Only after all called workflows succeed does a separate job with
contents-write permission create an annotated tag and GitHub source release
at the tested commit. It rechecks main has not advanced, refuses tag
collisions, and never overwrites a published release. The release notes
include the tested commit and workflow URL. No application installer
assets or consumer compatibility claims are implied. The source archives
provided by GitHub are the release artifacts; the package catalog remains
an independently verified distribution origin. Pull requests validate
release metadata without publication. Rerun or dispatch is a recovery
option, not a normal manual tagging requirement.

### Agent lifecycle composition fixture

The loopback TLS signed-release fixture continues from caller-authenticated
metadata and detached signature verification to machine-mode envelope
verification, unmanaged file replacement, failed and successful precommit
health probes, interrupted replacement recovery, and verified removal.
The test checks the old installation survives a rejected probe, the
candidate remains intact, incorrect survivor metadata refuses recovery,
and the installed file is removed only after its digest is checked. It
uses a synthetic local CA/key and a trusted test Racket executable; the
interruption is a constructed filesystem state, not a process-kill test.
This is conditional on the existing OpenSSL fixture prerequisite. It is
not a production signing, native installer or actual application restart
qualification. Independent product policy and trust are not replaced.

## 0.4 candidate preparation

The published stable v0.3.0 annotated tag resolves to
`bcbf101a986ca10a26145341d7f5152072122ed2` (PRs #75 and #76).
After publication, #77 and #78 were cumulatively integrated into main at
`82482c057914001d1079638422a1f5de6de47472`; the final merge tree equals
#78's qualified tree. Both exact PR heads passed the six source jobs,
three independent candidate installs and three native Windows jobs.
The cancelled macOS Racket 9.0 job on #78 passed on rerun.

Prepare package version 0.4 and release tag v0.4.0 on a candidate branch
with the composed signed TLS-to-Agent lifecycle acceptance fixture.
The independent install workflow additionally imports the directory
integrity API and validates the installed machine capability response,
including the optional bounded health probe contract. Keep the previous
0.3 and general installed-package smoke checks. The composed fixture and
new checks must pass on the exact candidate, and the final merge tree must
match it. Then allow the existing Release workflow to qualify exact main
and publish; never move the v0.3.0 tag or bypass a gate.

This is a source-package release. It does not certify production signing,
all native bundle layouts, real product upgrades or framework adoption.

## Consumer migration checkpoint (2026-12-09)

The published v0.3.0 tag resolves to the immutable qualified commit
`bcbf101a986ca10a26145341d7f5152072122ed2`. The v0.4.0 candidate is
PR #79; do not use its unmerged APIs as a published dependency floor.

A fresh read of the consumer repositories found the following:

| Consumer | Main revision | Integration PR | Status at inspection |
| --- | --- | --- | --- |
| Glaze | `a90df3652887c83981a416294d4e244f107ea171` | [#216](https://github.com/turlamai-labs/glaze/pull/216) | Open; conflicting with main, 11 commits behind; CI unsuccessful |
| Rivet | `1be9720263154b232747e8e9c6b77f66f1d2a430` | [#510](https://github.com/turlamai-labs/rivet/pull/510) | Open; 26 commits behind; existing head checks successful |

Neither inspected main package declares Waybill in info.rkt. A stale PR's
checks do not qualify a new merge result. Reconcile each PR in its own
consumer repository against the current main, retaining existing public
contracts and identity/signature policy, and repeat its source and actual
upgrade acceptance. First qualify only artifact verification against a
pinned v0.3.0 commit; do not simultaneously replace native installer
ownership, runtime staging, process supervision or the lifecycle journal.

For an isolated test installation, use a clean Racket user scope and an
explicit Git revision (not an unpinned catalog source):

```sh
raco pkg install --scope user --auto --no-docs --name waybill \
  https://github.com/turlamai-labs/waybill.git#bcbf101a986ca10a26145341d7f5152072122ed2
raco pkg show --scope user waybill
raco test -p waybill
```

The first migration should preserve the consumer's error translation,
trusted manifest parsing, detached signature validation, download
progress and cancellation semantics. Only after differential regression
and exact-merge qualification should the consumer declare the tested
published version floor. Product-specific real upgrade and signing
acceptance remains open; no consumer modifications are implied by this
checkpoint.

## 0.4.1 maintenance candidate

Stable v0.4.0 was published on 2026-12-09 at 21:30:54 UTC. The
annotated tag resolves to `21c5de82cde5cf53b40be750230179bdddca030c`.
The v0.4.1 candidate is cumulative: it includes the cancellation
readiness fix and independent-install trigger correction from #80
and the explicit GPG keyring preflight from #81. No machine-protocol
version or public command shape is changed. Existing valid GPG keyring
paths and cancellation events retain their documented behavior.

At inspection, #80 passed all three independent installs and five
source jobs; #81 passed two independent installs and five source jobs.
Their remaining macOS jobs were cancelled, not reported as assertion
failures. These incomplete matrices alone are insufficient for release.
Rather than repeatedly qualify partial stacks, run the full source,
independent-install, native Windows and metadata gates on the cumulative
patch candidate. Confirm the exact dependency heads are ancestors, the
candidate merge tree equals the qualified head tree and every required
job passes. Only then integrate the cumulative candidate and let the
exact-main release workflow publish v0.4.1. Do not retag v0.4.0 or treat
cancelled checks as passing. Production credentials and downstream real
product upgrade acceptance remain separate.

## Consumer checkpoint (2026-12-10)

Glaze main `ff7e08bfd533f123c7df6d98cda3345555e5a4f9` now declares
Waybill >= 0.3 and its update.rkt imports and uses verify-artifact! and
download-artifact!, translating size-mismatch and digest-mismatch by
structured reason and preserving its own Ed25519 signature callback.
Its wrapper passes progress, cancellation, explicit CA and network deadlines
through to Waybill. This supersedes the earlier no-dependency baseline;
it is not proof of a real upgrade or native signing acceptance. The older
Glaze #216 remains open and conflicts with main; reconcile or close it in
that repository rather than merge stale changes. Rivet main
`1be9720263154b232747e8e9c6b77f66f1d2a430` still does not declare Waybill;
its #510 remains open, and its updater still implements transfer and
integrity operations locally.

Use the transfer adapter compatibility contract and its regression test
as the migration baseline. Specifically distinguish overlong transfer
(byte-limit) from short body (size-mismatch) when preserving historical
error translation, ensure signature validators return a non-false value
only after actual verification, and never report success at 100% progress.
This fixture is independent of either consumer and does not certify its
wire format, native installation, identity or actual upgrade behavior.

## 0.4.2 maintenance candidate

The v0.4.1 candidate passed all 12 source, independent install and
native Windows jobs and was merged at
`7309843c922fce7e4ff6b1b3b88bc8e5c519c0c6`. At this checkpoint its
stable release is not yet visible. Keep main unchanged until publication
is confirmed, including the annotated tag target. The Release workflow
supports manual main-only dispatch and scheduled retry; do not create a
manual tag to bypass qualification.

PR #84 cumulatively includes #83's consumer compatibility regression and
the MSI explicit source/output alias guard. Its previous exact head
`9e69e615977ae70beeebb9da03cd6d0a16993084` passed all 12 jobs and
Release preflight after a Windows Racket 9.3 rerun. The original Windows
failure occurred during package installation and native certificate-store
loading, not an MSI assertion. No TLS verification workaround is used.
The #83 exact head is an ancestor. Prepare the canonical 0.4.2 metadata
on the existing #84 branch, and qualify the updated head independently.
Once v0.4.1 is published, retarget to main, confirm ancestor and exact-tree
equality, integrate cumulatively, and allow exact-main release qualification.
This patch changes neither the machine schema version nor the supported
command shapes. Native signing and real consumer upgrades remain distinct
acceptance gates.

## 0.4.3 maintenance candidate

Stable v0.4.1 was published at 2026-12-10 23:09:12 UTC; its
annotated tag resolves to `7309843c922fce7e4ff6b1b3b88bc8e5c519c0c6`.
The cumulative v0.4.2 PR #84 passed all 12 qualification jobs and
metadata preflight, and main `bb13b2ec28991951343f244e4835b67fdcb895e2`
matches the qualified tree. At this checkpoint the v0.4.2 release and
tag are not yet visible. Preserve main until publication is confirmed.

The sole v0.4.3 behavior change is the shared response-header policy for
selected artifacts (#85). Its exact previous head
`ab086c205e5aaa7ca8015d7260981710256b9c5e` passed
[source CI](https://github.com/turlamai-labs/waybill/actions/runs/48714475391),
[independent installations](https://github.com/turlamai-labs/waybill/actions/runs/48714475406)
and [release preflight](https://github.com/turlamai-labs/waybill/actions/runs/48714475361).
Its merge candidate tree matched that qualified head. This is not a
claim of complete underlying HTTP framing validation. No machine schema
or command argument changes are introduced. Prepare canonical package
and release metadata on the same branch and require fresh exact-head
qualification, including native Windows qualification triggered by the
metadata change. Confirm the v0.4.2 annotated tag target and exact merge
tree before merging. Keep production credential and real consumer upgrade
acceptance separate. Do not create a manual release tag or weaken any
gate. Prefer stable maintenance and actual consumer evidence over new
feature work.
