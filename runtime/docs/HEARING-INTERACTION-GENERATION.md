# Explicit hearing-to-interaction generation · runtime v0.2.0

This optional host path is disabled by default. It is not a replacement for the
finite-rule scene/route/creature confirmations, and adds no model startup,
automatic retries, notes saved on behalf of the user, or external actions.

## Host configuration and request

The `npm start` scene lab remains model-free unless the operator supplies **both**
variables below. Use Node 24.22.1+ (24.x) and a trusted, independently started
local server implementing `/v1/chat/completions`. Port 8080 and the model label
below are examples; substitute the actual local listener and label.

```sh
cd runtime
SUMMON_SCENE_DATA="$(mktemp -d)" \
  SUMMON_HEARING_MODEL_ENDPOINT=http://127.0.0.1:8080/v1/chat/completions \
  SUMMON_HEARING_MODEL_ID=local-model \
  npm start
```

The scene lab still listens only on `127.0.0.1:8091`. The model endpoint must use
the literal IPv4 loopback address and the exact completion path, with no
credentials, query string, or redirects. Partial or malformed configuration
stops startup before state is created. A successful startup checks config
syntax, not model health. The adapter waits at most 20 seconds per request;
the hearing event keeps its existing, separate expiry. Start with synthetic
speech and a disposable state directory: the selected server receives recognized
text, not audio, and the operator must ensure it does not forward or log it.
For actual local speech recognition, separately follow the
[perception configuration](../../docs/PERCEPTION-SCENE-BRIDGE.md).
This is not a phone-reachable endpoint or a way to bypass native permission or
authentication requirements.

A trusted host may pass `localSenses(scene, dir, {interactionPlanner, ttlMs})`.
`interactionPlanner` defaults to `null`; `ttlMs` defaults to 30000 and must be an
integer in 1..60000. A planner implements `generate({text}, {signal})` returning
`{proposal, modelId}`; the proposal is a `compileInteractionProposal` result.
`LocalInteractionPlanner` is the separate opt-in loopback transport. Model labels
are host-supplied descriptions, not cryptographic evidence of inference.

After actual hearing ingest, explicitly POST `/scene/interaction-generate` with
exactly `{eventId, context}` and the existing loopback lab headers. No posted
transcript, model output, program or source receipt is accepted. The in-process
method also accepts `{signal}` as its second argument. Normal HTTP request-body
completion is not cancellation; a disconnected unfinished response is.

Only the latest, real-processing hearing observation without a finite candidate,
route or creature proposal can be used. With an enabled planner the bridge retains
at most one transcription, at most 16 KiB, until its event deadline, next ingest
attempt, completion/failure, or close. With no planner it retains none for this
purpose. The legacy perception processor's own behavior is unchanged.

Both before and after the planner await, the bridge checks the event, current
scene, creature generation and hearing permission, mapped legacy subject, and
completed legacy perception authority. An expired event is latched by SceneLab.
Each source can be attempted only once; concurrent calls do not create another
attempt. A rejected/failed attempt is not automatically retried. Restart or cache
loss cannot reconstruct a source from an old event ID.

## Results

Successful responses use `schema: hearing-interaction-generation.v1`, `eventId`,
`context`, `kind`, `creation`, `replayed`, `modelId`,
`sourceTrust: host-supplied-metadata`, `plannerInvoked`, `speech: null`, and
`voiceAvailable: false`. A first result also has `proposal`.

- `form`: a compiled program creates a draft with **all values null**. `creation`
  contains the durable command query (`status`, `commandId`, `ack`). No note is
  saved. Edit and explicit save remain separate existing APIs.
- `clarify` / `none`: returned text is a proposal, not an executed action;
  `creation` is null and no draft is created.
- Repeating a successful form request returns only the original creation fact,
  with `replayed: true`, `plannerInvoked: false`, `modelId: null`, no proposal,
  and no session read/reopen. This also works after bridge restart and after
  the original event is marked retired by recycling, while its stored event
  record and completed creation command remain available. This historical fact
  query does not restore source authority or permit another generation. The
  existing command-query API can also retrieve the creation fact.

Command/session IDs use a fixed digest of the event ID. Generation revokes the
old event's cached deterministic speech, rather than replacing its text under the
same speech identity. The original `/scene/sense` companion reply is still a
finite-rule reply, not the model's response. This path generates no new audio.

Deadline, caller cancellation, close and a new ingest attempt abort local waiting.
An adapter that ignores abort still holds the bridge's single-flight lock until
its underlying promise settles. This does **not** prove that a model server has
stopped computing or erased hidden state. Late results cannot create a draft.

Raw source text is not separately persisted or logged by this bridge. Generated
titles/labels/options may derive from user text and are persisted with the
interaction program; it would be incorrect to claim no user-derived text can
reach disk.

## Verification scope

`node --test test/hearing-interaction-generation.test.js` exercises fixture ASR, in-process fixture planners, and an
HTTP fixture server through the configured loopback adapter. It covers empty drafts, fact-only replay after close
and restart, strict request shapes, disabled planner, stale sources, one-shot
clarification/refusal/failure, pre/post authorization changes, expiration, late
results, single-flight cancellation, HTTP success and real client disconnect.
These tests establish host-state boundaries, **not** model inference quality or
real microphone/ASR/model end-to-end evidence. The default runtime remains
model-free.

## Preserving an open draft

Generating from hearing proposes a new temporary form, not a revision,
close, or save of a draft already open. If a draft was open at planner start
or is open when a form proposal returns, the local host responds with
`409 interaction_preserve_open_draft`. It does not change the current draft
reference, fields, values, revision, or save count. A clarification or
no-form response can still return without changing the draft. The hearing
screen explains the conflict and does not open a new form or automatically
retry. Return to the existing draft and resolve it explicitly; after that,
a fresh hearing turn may create a new empty form.

The planner is only passed the recognized utterance, never the previous
draft's contents. This check does not infer whether spoken corrections
were understood. The selected recognizer can still mishear field labels
or a withdrawal. It also does not verify unsynced native UI edits on a
physical device or provide a spoken editing capability.

```sh
node --test runtime/test/hearing-interaction-generation.test.js
# Optional: use the two pinned synthetic Mandarin WAV fixtures in one directory,
# plus the existing local Vosk 0.3.45 runtime and vosk-model-small-cn-0.22.
SENSE_ASR_ENGINE=vosk SENSE_PYTHON=/path/to/python \
  SENSE_VOSK_MODEL=/path/to/vosk-model-small-cn-0.22 \
  SUMMON_TEST_OPEN_DRAFT_WAV=/fixture/withdraw-short.wav \
  node --test runtime/test/hearing-open-draft.test.js
```

The optional test uses actual WAV→Vosk→PerceptionService→Node loopback HTTP
against a simulated edited draft. A controlled planner returns a wrong form
on purpose after a recognized withdrawal, then a no-form result on another
fresh capture. The host preserves the draft in both cases. After explicit
close, the separately recorded simple request may open an empty draft
without saving. No commercial model, real microphone, or deployment is used.
