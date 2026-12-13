#lang scribble/manual

@title{Waybill}
@author{TurLamAI}
@defmodule[waybill]

Waybill packages, signs, transfers and installs software artifacts using
authenticated metadata supplied by the caller. It is independent of Rivet
and Glaze.

@section{Agent CLI}

@tt{raco waybill --json capabilities} discovers the version 1 JSON
protocol and supported commands. @tt{--json verify} and
@tt{--json download} accept the original positional arguments;
@tt{--json request} reads one JSON request object of at most 65536 bytes
from standard input through EOF. A request contains the fields
@tt{schema_version} (1), @tt{command}, and @tt{args} (an array of
strings). Output is one JSON result object with @tt{schema_version},
@tt{ok}, and either @tt{result} or @tt{error}. Exit codes are 0 for
success, 2 for invalid requests, 3 for deliberate transfer, envelope
verification or directory-integrity failures,
and 4 for other operational failures. Native exception messages are
not included in machine output. Only advertised commands support this
mode; human-mode packaging commands are unchanged.
The optional @tt{--json-events} mode emits newline-delimited JSON
records, flushed individually: zero or more @tt{download-progress}
events with @tt{bytes_received} and @tt{expected_bytes}, then one
@tt{result} record with the same success or error envelope and an
@tt{event} field. Progress reports received bytes, not verification
or publication. The process exit statuses are unchanged.
@tt{--json build-archive ROOT DESTINATION FORMAT LAYOUT} additionally
supports @tt{zip}, @tt{tar.gz}, @tt{tar.xz} and @tt{tar.bz2}, with
@tt{directory} or @tt{contents} layout. Its result reports @tt{built},
@tt{format} and @tt{layout}. The capability describes required native
tools and trusted inputs; no signature, reproducibility or installation
claim is implied. Native tools must be provided by the caller.
Archive construction in event mode emits only a terminal record.

All 12 native packaging commands also accept the original positional
arguments in either machine mode. Capability discovery provides the
command, argument names, native tool names, trusted-input requirement,
and architecture or strategy choices where applicable. Native build
results report @tt{built}, @tt{command} and @tt{format}; MSI additionally
reports @tt{architecture}, and DMG reports @tt{strategy}. Native
tool diagnostics are not serialized. These commands do not sign or
install packages, provision toolchains, or guarantee that a native
tool does not perform other actions from trusted build scripts.
Run trusted build inputs in an appropriately isolated environment. Consumers
must continuously drain stdout; the progress handoff is synchronous
and a blocked output consumer may delay process completion. Callers must
authenticate metadata before verifying or downloading artifacts.

@section{API}

@tt{download-artifact!} accepts an HTTPS URL and destination.
@tt{receive-artifact!} accepts an input port and destination. Both require
@tt{#:size}, @tt{#:sha256}, and @tt{#:maximum-bytes}. Optional keywords
include @tt{#:validate}, @tt{#:on-progress}, @tt{#:progress-every}, @tt{#:stall-timeout-seconds},
and @tt{#:total-timeout-seconds}. Both return the destination on success.
The stall timeout must be finite and positive; the total timeout must be
finite and positive or false. Invalid limits are rejected before staging
or network access. The body total deadline uses a monotonic clock.
For HTTPS downloads only, @tt{#:connect-timeout-seconds} optionally
bounds each connection and response-header phase. Its default is false;
when supplied it must be a finite positive number. This limit is separate
from body stall and total download deadlines. @tt{#:trusted-ca-file} accepts a PEM root
certificate file in place of the default trust roots. Certificate and
hostname verification remain mandatory and trust is scoped to one download.
The standalone command @tt{raco waybill download HTTPS_URL FILE SIZE SHA256 MAX_BYTES}
also accepts trailing @tt{--ca-file PEM_FILE}. The digest and size still
require independently authenticated metadata.

The receive operation does not close the caller's input port.
The progress interval is a positive byte count or false for the default
(approximately one percent of the signed artifact size, at least one byte).
Progress reports zero initially and the final byte count on completion.

@tt{verify-artifact!} accepts a path, expected size and hexadecimal SHA-256,
and optional @tt{#:validate}. The validation callback receives the file path;
returning false or raising rejects the artifact. The callback must not modify
the file. Download and receive publish only after verification.

@section{Structured transfer failures}

@tt{exn:fail:waybill:transfer?} identifies deliberate transfer failures.
The accessors @tt{exn:fail:waybill:transfer-operation},
@tt{exn:fail:waybill:transfer-reason} and
@tt{exn:fail:waybill:transfer-http-status} return the raising operation,
a stable reason symbol, and an HTTP status integer or false. The subtype
preserves existing @tt{exn:fail?} handling and diagnostics. Reasons are
@tt{cancelled}, @tt{connect-timeout}, @tt{stall-timeout}, @tt{total-timeout},
@tt{byte-limit}, @tt{invalid-size-limit}, @tt{size-mismatch},
@tt{digest-mismatch}, @tt{validation-rejected}, @tt{url-policy},
@tt{redirect-limit}, @tt{redirect-location}, @tt{http-status}, and
@tt{invalid-http-status}, @tt{response-framing}, and
@tt{response-length-mismatch}. Nested verification and reception report the
operation that raised the failure. Native exceptions and exceptions
raised by callbacks remain unchanged. No automatic retry is implied.

@section{Transfer cancellation}

@tt{receive-artifact!}, @tt{download-artifact!} and
@tt{fetch-https-bytes} accept optional @tt{#:cancel-evt} (false by default).
Supply a persistent, non-consuming event, for example
@tt{semaphore-peek-evt} on a semaphore posted once to request cancellation.
Cancellation observed before publication raises the structured
@tt{cancelled} reason. Network operations shut down their own custodian;
direct reception cooperates at read waits and before and after
verification, without closing the caller's port. Cancellation does not
interrupt arbitrary caller callbacks or filesystem operations in direct
reception, or undo an already committed rename. Network cancellation
may stop worker-owned callbacks; they must tolerate interruption.

@section{Bounded transfer retry}

@tt{retryable-transfer-failure?} accepts any value and returns true only
for structured connection, stall or total timeouts and HTTP statuses
408, 502 and 504 without an invalid Retry-After, or 429 and 503 with
a valid Retry-After. @tt{exn:fail:waybill:transfer-retry-after} returns
exact nonnegative seconds, false for absent, or @tt{invalid} for an
unusable value. @tt{call-with-transfer-retry} accepts a zero-argument
thunk that performs a fresh, bounded, repeatable transfer. Optional
@tt{#:maximum-attempts} defaults to 3 (including the initial attempt);
@tt{#:initial-delay-seconds} and @tt{#:maximum-delay-seconds} default to
0.25 and 2. Delays double up to the cap. A server delay increases
the wait but is never shortened: if the actual delay exceeds the cap,
the original failure is raised. The callback receives the actual wait.
@tt{#:cancel-evt} cooperates
between attempts and during backoff; pass the same event to the transfer
itself. @tt{#:on-retry} receives the failed attempt number, original
exception and next delay in seconds. The last failure is re-raised.
This wrapper does not impose an aggregate execution deadline on arbitrary
thunks, and must not enclose signature verification of metadata,
installation or other non-repeatable operations. No transfer retries
automatically unless the caller opts in.

@section{Bounded metadata fetch}

All HTTPS retrieval APIs validate response headers. Selected artifact downloads
reject a declared Content-Length inconsistent with the authenticated size
before progress or validation callbacks; streamed size and SHA-256 checks
remain mandatory. The metadata and streaming file fetches validate a declared Content-Length
against the cap and actual received byte count. They reject duplicate
lengths, simultaneous length and transfer coding, unsolicited content
encodings and transfer codings other than a single chunked coding.
HTTPS requests disable transparent content decoding. Chunk framing and
underlying transport allocation are handled by Racket's HTTP library;
these checks do not authenticate the release content.

@tt{fetch-https-bytes} accepts an HTTPS URL and required
@tt{#:maximum-bytes} (a positive exact integer). It returns immutable bytes
only after a complete successful response within that limit. The optional
@tt{#:connect-timeout-seconds}, @tt{#:stall-timeout-seconds}, and
@tt{#:total-timeout-seconds} default to 10, 10, and 30 seconds and must be
finite positive numbers. @tt{#:trusted-ca-file} replaces the default roots
for this fetch; HTTPS and hostname verification remain mandatory at every
hop. No destination file is created. These are transport-authenticated
bytes, not verified release metadata; authenticate the signed envelope
before parsing or trusting artifact selection.

@section{Bounded HTTPS file retrieval}

@tt{fetch-https-file!} accepts a URL, destination, required
@tt{#:maximum-bytes} (positive exact integer), and required @tt{#:sha256}
(a trusted SHA-256 hex digest or explicit false for unverified metadata).
It streams to private staging, enforces the byte limit independently of
HTTP Content-Length, checks the declared length when present, and
optionally verifies the digest and invokes @tt{#:validate}. Optional
@tt{#:validate-headers} receives a list of immutable byte strings for the
final HTTP 200 response headers after mandatory framing and declared
byte-cap checks, before body copying and progress. Redirect headers are
not passed to this callback. It runs in the network worker; returning
false raises non-retryable @tt{validation-rejected}, and exceptions
propagate unchanged. The default does not impose a media-type policy.
Headers do not authenticate the body. Returning false or raising from
either validation callback rejects publication. It returns the destination after
successful replacement. The progress interval defaults to 65536 bytes.
Finite positive connection, stall and total deadlines default to 10,
60 and 1800 seconds. It supports explicit CA roots and cancellation.
Use authenticated artifact download when a signed size is available.
Content-Length and TLS alone do not authenticate release content.

@section{Responsibility}

The caller authenticates feed bytes and chooses artifacts. Waybill provides
unmanaged installation and recovery primitives. Products own trust policy,
process control, release identity verification and native platform adapters.

@section{Signed manifest envelopes}

@tt{waybill/manifest/envelope} provides @tt{verify-signed-envelope};
@tt{waybill/manifest/ed25519} provides @tt{verify-ed25519-envelope}.
Both accept @tt{#:maximum-bytes}, a positive exact integer. The default
@tt{default-envelope-maximum-bytes} (exported by the envelope module) is
4 MiB. The limit covers the entire encoded JSON envelope, including
metadata and base64 text. The verifier reads at most one byte beyond the
limit and rejects oversized input before invoking the trusted-key resolver,
signature verifier or payload parser. It does not close the input port or
impose I/O deadlines; the caller owns those responsibilities. The default
limit and signature format are unchanged.

@section{Update channels}

@tt{waybill/channel} exports @tt{valid-update-channel?} and
@tt{channel-accepts-version?}. The former returns a boolean for the symbols
@tt{stable}, @tt{beta}, and @tt{dev}. The latter validates the channel and
SemVer string, then evaluates the existing Rivet/Glaze channel policy.
Stable accepts releases, beta also accepts beta prerelease identifiers,
and dev accepts all valid versions. Build metadata does not affect channel
eligibility. The caller still chooses the desired channel and authenticates
feed metadata before using the policy. SemVer validation remains in Keel.

@section{Release sibling URLs}

@tt{waybill/release-url} exports @tt{release-sibling-url}. Given a
caller-approved absolute HTTPS release file URL and a single filename
consisting of ASCII unreserved characters, it replaces the final path
segment, retains the parsed origin and directory, and discards query and
fragment. Empty segments, dot segments, decoded reserved characters and
path parameters are rejected. It performs no network I/O, authentication
or redirect enforcement. For opaque or presigned URLs, supply an explicit
caller-approved URL instead.

@section{Single-file removal}

@tt{waybill/install/transaction} provides @tt{uninstall-file!} for a
caller-owned unmanaged regular file. The caller must stop the application
and control the parent directory. The optional @tt{#:check} callback
receives the installed path and must return true to authorize removal;
it must not modify the file. The operation returns the symbol
@tt{removed} on success or @tt{absent} if there was no file.
An unfinished transaction must be recovered before removal or installation.
@tt{recover-file-install!} rolls back an uncommitted removal and returns
@tt{rolled-back}, or completes a committed removal and returns @tt{removed}.
Recovery handles process interruption, not power-loss durability.
Native package managers retain responsibility for their own uninstall
operations. Directory installations use a separate transaction API;
do not switch transaction types on a destination with unfinished work.

@section[#:tag "packaging"]{Packaging and distribution}

The standalone @tt{raco waybill --help} lists all thirteen packaging and
archive construction commands. Native builders consume caller-prepared
payloads or manifests. Native tools, signing credentials and product
package identities remain caller-owned. Actual installer upgrade and
signing compatibility require separate product qualification.

@section[#:tag "install-lifecycle"]{Directory installation and update lifecycle}

@tt{waybill/install/directory} provides @tt{install-directory!},
@tt{uninstall-directory!} and @tt{recover-directory-install!}. Installation
consumes a prepared sibling directory. Removal requires an explicit
@tt{#:check} callback to authorize the unmanaged installation.

@tt{waybill/install/process} provides @tt{run-health-check!}, a bounded
probe for a short-lived direct child with an absolute executable path.
@tt{waybill/install/update} provides @tt{apply-file-update!} and
@tt{apply-directory-update!}, requiring @tt{#:stop}, @tt{#:check},
@tt{#:health-check} and @tt{#:restart} callbacks. Failures identify the
stop, install or restart phase; restart failure after commit does not
roll back installation.

@section[#:tag "persistent-recovery"]{Persistent update recovery}

@tt{waybill/install/journaled-update} exports
@tt{apply-journaled-file-update!} and @tt{apply-journaled-directory-update!}
with the same lifecycle callbacks. Before stopping the application,
they reject invalid source or target kinds, aliasing and outstanding raw
transactions. Recovery refuses conflicting or unrelated removal markers.
@tt{pending-update-phase} reports the
installation kind and phase or false. @tt{recover-journaled-update!}
requires @tt{#:quiesce} (destination and phase) and @tt{#:reconcile}
(destination, phase and filesystem recovery result). Reconciliation
must verify the surviving installation and make a product-specific
restart decision. It must be safe to retry. Recovery does not blindly
replay external side effects. All cooperating operations share a
persistent installation lock. These primitives address process
interruption, not power-loss durability. Never remove the lock file.

@section{Agent build environment discovery}

@tt{raco waybill --json doctor} reports the host OS, runtime architecture
and Racket version, and lists required and missing executables for every
advertised builder variant. It uses executable lookup only, returns no
filesystem paths, does not invoke tools and does not change the build
environment. Missing tools do not cause a nonzero exit status. A report
of @tt{tools-found} means only that the listed executables were located;
versions, extensions, SDKs, codecs, permissions and trusted build inputs
still require separate verification. Both machine output modes and the
stdin request transport support this command.

@section{Agent signature operations}

@tt{--json verify-envelope ENVELOPE KEY_ID PUBLIC_KEY_FILE MAX_BYTES}
verifies the bounded encoded envelope against the explicitly trusted
key ID and raw 32-byte Ed25519 public key. The CLI limits the encoded
input to at most the default 4 MiB envelope cap. Successful verification
reports the payload byte count, not the payload, its interpretation or
release eligibility. Rejected envelopes return exit status 3 and code
@tt{envelope-rejected}; missing files and invalid public key files return
operational failure (4). Invalid CLI arguments return 2.

@tt{--json sign-gpg ARTIFACT DESTINATION KEY} optionally accepts
@tt{--homedir DIRECTORY}. It delegates to the existing staged detached
signature builder using caller-provisioned GPG keys and agent state.
No passphrase or private key is accepted in either machine transport.
Success means the builder published a detached signature, not that a
recipient has independently authenticated it. Credential provisioning,
key trust, and product policy remain caller-owned.

@tt{--json sign-authenticode SOURCE DESTINATION CERTIFICATE_SHA1 TIMESTAMP_URL}
and @tt{--json sign-notarize-dmg SOURCE DESTINATION IDENTITY NOTARY_PROFILE}
reuse the staged native signing workflows. They require preconfigured
certificate-store or keychain identities, respectively. Authenticode
includes native verification; DMG includes signing, verification,
notarization, stapling and final verification before publication.
The CLI does not provision credentials or supply passwords. It does not
claim recipient trust or installer qualification. The doctor report has
a separate signers array for executable lookup, not credential checks.

@section{Agent unmanaged single-file transactions}

@tt{install-file} requires the source, destination, authenticated size
and SHA-256, the literal @tt{quiescent}, and either @tt{absent} or the
previous file's authenticated size and digest. The old-state check,
staged-file verification and installed-file verification run under the
shared lifecycle lock. This is a filesystem transaction, not a runtime
health probe. @tt{uninstall-file} requires the installed size and digest
and the same explicit quiescence assertion. The caller owns the trusted
parent and process coordination. @tt{update-status} is a read-only
snapshot of journal phase and reserved transaction markers, not a lock
or recovery authorization. No native package manager, automatic process
control, directory installation or journal recovery is exposed here.
The @tt{recover-file} command requires explicit quiescence and either
@tt{absent} or a trusted size/digest for the expected survivor.
It checks the prospective surviving file under the lifecycle lock before
raw transaction recovery and verifies the final state afterward.
Conflicting or malformed markers, unexplained missing installations,
and unfinished lifecycle journals are rejected. This is not an
arbitrary rollback to a historical version.

@section{Plain directory integrity}

@tt{waybill/install/tree-integrity} exports @tt{directory-tree-sha256},
@tt{verify-directory-tree!}, @tt{tree-integrity-profile},
@tt{tree-integrity-maximum-entries} and the tree-integrity exception
predicate and reason accessor. Supply @tt{#:maximum-bytes} to bound
aggregate logical file size. The plain-tree-v1 profile hashes a canonical
sorted tree record including the root, relative paths, empty directories,
regular file SHA-256 and basic mode bits. It rejects unsupported names,
links, special files, special permission bits and hard-linked regular
files when reported by the filesystem. See the directory integrity
specification in the repository for the exact encoding and limits.
The machine command @tt{verify-directory ROOT SHA256 MAX_BYTES} checks
an independently authenticated expected digest; it does not install
or remove a directory. Keep trees quiescent and trusted. The profile
is not a complete platform bundle, ACL or extended attribute verifier.

@section{Agent plain directory transactions}

The machine commands @tt{install-directory}, @tt{uninstall-directory}
and @tt{recover-directory} require explicit quiescence and an authenticated
plain-tree-v1 digest with a maximum aggregate file size. Installation
requires an absent destination or verified old tree and consumes the
prepared sibling directory after validation. Source and installed tree
are checked before commit. Removal authenticates the installed tree.
Raw recovery authenticates the expected survivor before recovery and
checks the resulting state; explicit absence is supported. These commands
are limited to caller-owned unmanaged plain trees and trusted markers,
not arbitrary directories, user data or native package-manager trees.
They do not perform runtime health checks or journaled lifecycle
reconciliation. Unsupported platform bundle metadata remains outside
the plain-tree-v1 profile.

@section{Agent installation health probe}

Both machine-mode install commands accept a trailing
@tt{--probe EXECUTABLE SIZE SHA256 TIMEOUT_SECONDS} followed by zero or
more argument strings. Supply an absolute path to a trusted short-lived
diagnostic and independently authenticated size and digest. The integer
timeout is 1 through 300 seconds. The probe is verified before mutation
and before execution; the installed content is verified before and after
the probe while the installation lock and rollback state are held.
A nonzero exit or timeout raises a redacted @tt{health-probe-failed}
operational error and triggers transaction rollback. No automatic restart,
descendant supervision or sandbox is provided. The success result has
@tt{health_probe_passed} set to true when a probe ran, otherwise JSON null.
