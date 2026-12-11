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

### Paired Mandarin withdrawal characterization (v0.4.0)

An opt-in matrix keeps the same captured waveform and recognition settings
while changing only whether the scene already holds an edited draft. The three
archived synthetic recordings are: the request ending before any withdrawal,
the whole turn with a short pause, and the same whole turn with a long pause.
Verify their hashes through the test. Use Vosk 0.3.45 with the original
`vosk-model-small-cn-0.22` model archive (SHA-256
`3af8b0e7e0f835ae9d414ce5df580237a3cfb08d586c9fbbb0f7ff29ad5b14ba`).

```sh
SENSE_ASR_ENGINE=vosk SENSE_PYTHON=/path/to/python \
  SENSE_VOSK_MODEL=/path/to/vosk-model-small-cn-0.22 \
  SUMMON_TEST_WITHDRAWAL_MATRIX_DIR=/path/to/pinned-synthetic-wavs \
  node --test runtime/test/hearing-withdrawal-matrix.test.js
```

With the pinned recognizer the exact phrase “不用了” was present for the
short-pause withdrawal but not the long-pause or ended controls. An earlier
baseline with the controlled always-form planner preserved every edited draft,
but created a new empty draft in all three empty-scene cases.

### Explicit final form withdrawal (v0.4.0)

After validating the latest hearing observation, the host can consume it
without calling the planner when the captured text is a standalone stop or
an explicit final reversal of a direct Mandarin form request. This creates,
edits, closes and saves no draft. The response is non-replayed
`kind: "none"`, with `plannerInvoked: false`, `modelId: null`, and no
creation, speech or verified semantics. The corresponding Flutter version
reports that no new form was generated rather than attributing it to a model.

The guard is deliberately narrow: questions, quoted text, a field-level
restriction, and a subsequent replacement request are not withdrawn by this
rule. The specific recognition of “表单” as “表带” only counts with both
explicit final withdrawal cues and a direct preceding form request.
In the pinned short-pause replay, generation is stopped with and without an
existing draft. The ended control still generates; the long-pause replay
remains unresolved because the recognizer did not preserve the exact wording.
These are synthetic recordings and a deliberately controlled planner; this is
not broad Mandarin understanding, native microphone, or device acceptance.

### Offline long-pause segmentation experiment (v0.4.0)

The previous matrix exposed a long-pause withdrawal that the unmodified
recognizer missed. The opt-in diagnostic below compares the real current Vosk
processor to a split at the midpoint of the longest interior quiet interval
(at least 600 ms, 20-ms RMS frames, threshold 48 in 16-bit PCM). It preserves
all samples and rejoins recognized text. For split cases it also transcribes
the same whole waveform with the same preloaded model and tests the joined
segments without inserted punctuation, so model loading and punctuation
changes are visible controls. It calls the existing form-withdrawal guard
unchanged. Nothing in the product invokes this diagnostic.

```sh
python3 -m unittest discover -s runtime/evaluation -p 'test_hearing_pause_pair.py'
python3 runtime/evaluation/hearing-pause-pair.py \
  /fixtures/Summon-ASR-regression-2026-12-08.zip \
  /fixtures/Summon-Mandarin-repair-2026-12-08-2300.tar.gz \
  /models/vosk-model-small-cn-0.22.zip /scratch/summon-pause \
  > pause-results.jsonl
```

Use Node 24, Python with Vosk 0.3.45, and local FFmpeg. The script checks
both fixture archives, their audio members and the model archive against
exact SHA-256 digests. These recordings are artificial. The six additional
wording cases are held out from this evaluation's threshold selection, not
new speakers or general device acceptance. Non-withdrawal cases test false
suppression; declining to stop does not prove that the planner understood a
field restriction or correctly generated a replacement.

Observed: 1/3 withdrawals stopped with the current processor versus 2/3
with segmentation; neither stopped any of the 12 non-withdrawals. Only three
recordings qualified for splitting. On the known long-pause case, splitting
recovered “不用了” and the guard stopped even without extra punctuation.
Whole-waveform decoding with the same preloaded model still missed it.
The separate wording case remained a miss. One whole-processor transcript
differed from the archived text, but both readings missed the same withdrawal.
On this machine the three split inferences took about 35–42% longer than
reusing the same model on the unsplit inputs (one run; not end-to-end latency).
Keep it opt-in evaluation only until independent held-out recordings show
broader gains and acceptable false suppression and latency.

#### New pause-matched utterances (v0.4.0)

A second diagnostic freezes eight new Mandarin utterance pairs (three
withdrawals, five controls: restrict, replace, quote, question, continue).
Each prefix/ending is synthesized once with the pinned Huayan voice; the
same exact pieces are rendered with 120 ms and 1,250 ms of added silence.
This controls the spoken words and audio across the pause lengths. It is
an unseen wording experiment, not unseen voices or a device test.

```sh
# Use Python with piper-tts 1.9.0 and the matching pinned voice/config.
python3 runtime/evaluation/make-new-pause-fixtures.py \
  /models/zh_CN-huayan-medium.onnx /scratch/new-pause-wav
# Use Python with Vosk 0.3.45, Node 24 and FFmpeg.
python3 runtime/evaluation/score-new-pause-fixtures.py \
  /scratch/new-pause-wav /models/vosk-model-small-cn-0.22.zip /scratch/models
```

The second script uses the same loaded recognizer model with fresh decoding
state for each whole or split part, no inserted punctuation, and calls the
unchanged production guard. The WAV manifest records exact bytes for replays;
new TTS synthesis is not assumed byte-identical. The clips and big models are
not bundled into the repository.

On this new set, all eight long clips and no short clips qualified for
splitting. Whole and split each recognized 2/6 withdrawal recordings
(1/3 long) with 0/10 false stops. The two affected user-intent cases have
different causes: the menu request is outside the current guard even with
the exact words; in the parcel request the exact words would stop, but both
decodes misrecognized the start of the request despite preserving the stop
phrase. Split decoding was approximately 22–41% slower on these eight
clips than whole decoding using the same loaded model (single run only).
Do not enable segmentation or broaden the guard solely to fit these samples.

### Opening the verified draft (v0.4.0)

Choosing to view a generated temporary draft starts a read and context
check, not an immediate route change. The original hearing screen stays
present until the exact draft and observation are verified and the user
is still waiting on that same screen. Cancellation, another capture,
permission changes, or losing that route prevent a late result from
opening. A failed verification does not auto-retry or silently clear an
already-created server draft; opening, creating, and saving remain separate.

```sh
cd app
flutter test --no-pub test/hearing_interaction_test.dart
```

The widget fixture exercises the real Home navigation with a local mock
transport; it does not test a phone, microphone, or remote service.
