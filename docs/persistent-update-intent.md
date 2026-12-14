# Persistent update intent

`waybill/install/journaled-update` adds opt-in persistent lifecycle intent
to the existing synchronous update APIs. Use
`apply-journaled-file-update!` or `apply-journaled-directory-update!`
with the same four required callbacks as `apply-file-update!`.

The reserved sibling paths `.waybill-update` and `.waybill-update-next`
hold a bounded versioned record published by same-directory rename.
The existing persistent sibling `.waybill-lock` is held for the full
journaled apply or recovery operation, including callbacks. All Waybill
file/directory installation, recovery, file/directory removal and synchronous
update operations share that lock; competing operations fail immediately.
Raw operations refuse an outstanding lifecycle journal. Never unlink the
lock file. The caller must coordinate external installers, control a trusted
parent directory and reserve all transaction paths. Callbacks
must not reenter apply or recovery. Phase queries are read-only snapshots,
not authorization to perform a competing operation. The protocol handles process interruption, not
power-loss durability or hostile filesystem writers.

Before invoking stop, the journaled API requires a valid source and target
kind, no alias between them, a sibling source for directory replacement,
and no outstanding raw file or directory transaction or orphan next record.
Invalid requests do not invoke application callbacks. These checks run
again after stop succeeds, before publishing install intent.

`pending-update-phase` returns false or a pair of the installation kind
and phase: stop, install, restart, or done. An intent is not proof that an
external callback completed. In particular, install may have committed
even when restart intent has not yet been published.

`recover-journaled-update!` requires two callbacks:
- `#:quiesce` takes destination and phase; return exactly true only once
  the application cannot hold installation files.
- `#:reconcile` takes destination, phase and filesystem recovery result.
  Authenticate the surviving version, inspect actual running state, and
  make the product-specific restart decision. Return exactly true only
  once reconciliation is complete.

Recovery returns 'clean, 'completed, or 'reconciled. A published done
record means restart or reconciliation already approved and needs only
journal cleanup.
Otherwise recovery never replays stop or restart automatically. Only an
unreconciled install phase may invoke raw filesystem recovery. A removal
marker, opposite-kind transaction, or raw transaction outside that phase
is rejected without changing the installation or clearing its journal.
Unexpected conflicting states require operator inspection; do not manually
delete transaction markers to force progress. Stop and restart phases
with no raw transaction report clean to reconciliation. A
rejected callback or failed recovery preserves the intent. Reconciliation
may be invoked again after interruption and must be idempotent.

Once filesystem recovery returns, the journal atomically records its
result before invoking reconciliation. Retries reuse the recorded result
and still require quiescence. The public phase query retains the original
phase. Successful reconciliation publishes done before journal deletion.
If the process exits after filesystem recovery but before its result is
published, the next attempt may report clean instead of rolled-back.
The filesystem recovery result alone does not identify the surviving version;
the product must verify actual installed identity and content on every
reconciliation. Neither the phase nor recovery result is an authenticated
release identifier.
This is not a persistent supervisor or a drop-in replacement for Rivet's
existing richer journal. The process-interruption regression suite
(`waybill-test/waybill-journaled-process.rkt`) exercises real child-process
termination at stop, precommit health checking, and postcommit restart
for both file and directory updates. It checks OS lock release, recovery,
persisted reconciliation retry, and cleanup. This fixture does not replace
consumer parity, production signing, or real product upgrade acceptance.
