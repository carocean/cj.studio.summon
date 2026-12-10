# Confirmed field narrowing (Unreleased)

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
