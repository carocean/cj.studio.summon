# Confirmed field narrowing (v0.4.0)

The local trusted host can narrow an existing temporary draft to an explicitly
chosen subset of its current fields. It cannot add fields, change labels or
requiredness, infer choices from a transcript, or overwrite a prior save. It
keeps existing field order and retained values. Dropping a field with any
non-null value is rejected. An unchanged selection, an empty selection, or an
unrecognized field ID is also rejected.

An authorized host calls `SceneLab.narrowInteraction` with a unique command ID,
the exact session and current session revision, the IDs to keep, and
`confirmation: 'keep-only-these-fields'`. **The marker is not authorization.**
The host must collect an explicit trusted decision; do not accept a marker from
a model, OCR, a transcript, or an untrusted client. This operation is not
exposed by HTTP and is not part of the model proposal grammar. It does not
save, publish, create a new session, or confirm that speech was understood.
The current scene and expiry still apply. An identical replay returns only
the recorded command result, never reopens the draft or rewrites saved data.

Run from the repository root with the supported Node runtime:

```sh
node --test runtime/test/interaction-narrow.test.js
```

The tests use an actual local SceneLab/SQLite session, a labeled synthetic
proposal, and one localhost HTTP negative control. No ASR model, Flutter UI,
physical device, or production identity flow has been integrated.

## Read-only review

A trusted host can call `SceneLab.previewNarrowInteraction` before asking
for confirmation. It passes only the exact `sessionId`, `expectedRevision`,
and `keepFieldIds`. The same projection used by the confirmed operation
returns ordered retained/removed field IDs and labels plus the current and
projected program digests. An omitted field with a non-null value is
rejected, not shown as removable. Field values, source metadata, and
confirmation tokens are not in the result.

This review does not mutate an active draft, issue a command receipt, consume
a write, or save. Like an ordinary read it can observe and record existing
expiry or invalidation. It is not authorization, a model proposal, a voice
editing command, or a client HTTP API. The host must obtain a separate
trusted decision and pass the same session revision to the existing command;
lateness, another edit, departure from the scene, or expiry still invalidates
the attempt. The UI/model must never transform unreviewed transcripts into
a host-confirmed selection.

```sh
node --test runtime/test/interaction-narrow-preview.test.js runtime/test/interaction-narrow.test.js
```

## Optional Flutter review sheet

An opt-in in-process adapter may provide a read-only host review through
`TemporaryInteractionSheet.narrowReview`. No default screen registers an
adapter, exposes an HTTP route, or uses ASR/model output as a decision. An
optional `onNarrowReviewDecision` callback receives one explicit tap, scoped
to the exact current draft. The sheet never sends an edit/save for this
tap; the adapter must verify owner, access, and revision and run the existing
trusted confirmation separately if appropriate.

The UI reconstructs the projected program digest from the current validated
declaration and exact retained IDs in their original order. It rejects
altered labels, duplicate or changed field sets, and any proposal to remove a
field with an existing value. It displays only labels. It suppresses reviews
on changed scope, stale revision, loss of access, inactive sheet state, local
unconfirmed changes, or a pending command. The click also rechecks the
latest review so revocation before a paint is effective. Dismissed and
confirmed reviews are remembered in the in-memory draft recovery, not
persisted or replayed. This is not a native voice-editing or device result.

```sh
cd app
flutter test --no-pub test/temporary_narrow_review_test.dart
```

The tests use Node 24 and actual disposable SceneLab SQLite state to
prepare the preview and to check a separately confirmed, exact projected
result; no real endpoint, model, audio, or user data is necessary.
