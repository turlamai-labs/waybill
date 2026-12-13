# Bounded HTTPS file retrieval

`fetch-https-file!` streams release sidecars and other files with no
authenticated size into private staging, instead of retaining the
whole response in memory.

```racket
(require waybill waybill/release-url)
(fetch-https-file!
 (release-sibling-url "https://example.com/releases/v1.2.3/manifest.json"
                      "manifest.json.sig")
 "manifest.json.sig"
 #:maximum-bytes 1048576
 #:sha256 #f)
```

The required SHA-256 option is either an independently trusted hex
digest or explicitly false. With false, the result is unverified
metadata, not a trusted installer. Authenticate it under the product's
existing policy before trusting it. When an authenticated size and
digest are available, use `download-artifact!` instead.

The required byte cap is a positive exact integer. Content-Length,
when present, is checked for validity, cap and agreement with actual
streamed bytes. Ambiguous Content-Length/Transfer-Encoding framing and
unsupported Content-Encoding or Transfer-Encoding are rejected.
A missing length is allowed with close-delimited or single chunked
transfer framing; the stream is still bounded independently. The byte
cap bounds bytes accepted by Waybill, not all underlying HTTP/TLS
allocation. Chunk framing is delegated to Racket's HTTP implementation.
Transparent content decoding is disabled. Framing checks are not
cryptographic integrity checks.

Optional `#:validate-headers` accepts a list of immutable byte strings
containing the final HTTP 200 response headers (without the status line).
It runs in the network worker after mandatory framing and declared
byte-cap checks, before body copying, progress or file validation.
Redirect headers are not passed to this callback. Returning false raises
a non-retryable `validation-rejected` transfer failure; exceptions
propagate unchanged. The default accepts all headers that pass mandatory
checks. Products can preserve their own media-type policy. Headers do
not authenticate the body or replace signature or digest validation.

Optional `#:validate` receives the staged path and must not modify it.
Returning false or raising rejects publication. An independently
trusted SHA-256, when provided, is checked before this callback.
Progress reports initial zero, intermediate byte counts at least
`#:progress-every` apart (default 65536) and the final count.
The operation returns the destination after replacement.

Finite positive per-hop connect/header, stall and overall network
deadlines default to 10, 60 and 1800 seconds. The same scoped CA,
HTTPS redirect and cancellation policies apply as for other network
operations. The destination is caller-owned; use a trusted parent
directory. On failure or observed cancellation, the staging directory
is cleaned up and the prior destination is preserved. Cancellation
cannot undo a completed rename. The caller is responsible for any
other side effects in validation and progress callbacks. No retries
are implicit; explicitly opt in for repeatable transfers.

Consumer compatibility (including legacy sibling download acceptance
and diagnostics) must be qualified separately.
