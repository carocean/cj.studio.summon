# Summon runtime changelog

This tracks versions of `runtime/`. The legacy server and microkernel lab retain their
own package versions. Read release documentation from the same Git tag as the code.

## 0.4.0

- This source release pairs the Node runtime 0.4.0 with the Flutter
  prototype 0.19.0+19. The legacy server and microkernel keep their
  independent versions. The changes below are local or synthetic unless
  an individual guide states evidence for a specific opt-in experiment.
  The release does not establish real-provider or native-device acceptance.

- A market route marked completed still needs its exact receipt after a
  lost reply. Unrelated or duplicate receipts do not unlock another
  route request or open an old map. An explicit read-only lookup can verify
  a matching original receipt beyond the recent history windows.

- Keep a verified focus-plan receipt or cancellation visible when scene
  refresh fails. Refresh before editing and never retry the plan save
  automatically.

- Covering the on-demand handoff route retires its pending operation, even
  if the user returns before the old reply. Confirmed results can be checked
  by the original handoff ID without resending.

- Separate handoff refresh failures from unconfirmed writes. A verified
  delivery or cancellation remains visible if a later scene read fails;
  the panel never redispatches while checking status.

- Refresh actual-use home shortcuts on regaining focus. Older usage replies
  cannot restore stale shortcuts or trigger selection.

- Leaving an avatar’s hearing page cancels its unsent microphone round, even
  if an explicitly requested stop finishes after another route takes over.

- Covering the perception route cancels pending or active microphone capture
  and discards unsent audio. Returning never restarts or sends it.

- An editable single-line field followed by another text field now offers
  keyboard Next. Multiline fields still accept line breaks, and neither action
  updates or saves the draft automatically.

- Close one-shot camera capture when another route covers it. A late photo
  cannot pop or expose media to the covering route.

- Escape on the focused, explicitly requested reading continuation control
  hides that control without moving or closing the reader.

- Changing just the reading background preserves a manually scrolled position;
  the prior viewport observation still expires. See the
  [local reading surface](runtime/docs/READING-SURFACE.md#background-only-edits-unreleased).

- Keep the hearing screen in place until an explicitly opened draft is
  verified. Cancelling a pending handoff cannot open a late result.

- Add an offline comparison for long-pause speech segmentation. The default
  speech processing and withdrawal policy are unchanged. Includes an unseen
  wording set that tests identical spoken parts with short and long pauses.

- An explicit final spoken withdrawal of a Mandarin form request can stop
  generation without invoking the planner or changing an existing draft.
  See [hearing generation](runtime/docs/HEARING-INTERACTION-GENERATION.md#explicit-final-form-withdrawal-unreleased).

- Characterize three pinned Mandarin recordings across both empty and edited-draft states using real offline ASR.

- Keep a newer route-voice request in control when an older stop finishes late.

- Discard a failed recording round and attempt to cancel its native recorder
  without waiting for the user to try recording again.

- End a stalled photo byte stream and discard its partial buffer, even when
  some data arrived before the deadline.

- Let the user return when either camera-file size check stops responding.
  Never preview a photo whose initial or final size check missed its deadline.

- Stop waiting after 15 seconds for a picture from the camera plugin. Close
  that session without reopening it or accepting a delayed photo.

- Skip fully offscreen lines in small grapheme-aligned groups when finding
  the next continuation in a deeply scrolled single-span local reader.

- Give the local host separate, one-use requests to advance once, show a
  repeatable reader control, or hide it. Stale requests cannot target a new view.

- Requested local continuation keeps keyboard focus between advances. A
  release from a stale viewport or a held-key repeat cannot advance it.

- An explicitly requested "Continue reading" control can advance the active
  local reader repeatedly. Each layout accepts only its own fresh activation.

- A separate opt-in local handle can advance the live reader from its current
  viewport observation. It installs no automatic turn trigger or saved progress.

- An authorized local reader can inspect its current rendered continuation
  boundary without scrolling or enabling a page-turn control.

- The explicitly opened local reader can expose a read-only viewport
  observation. Reflow and scrolling retire previous observations without
  requiring a change to the source revision.

- Convert measured grapheme boundaries to exact source block/scalar
  addresses without treating inserted display separators as source.

- Add a real Flutter viewport-reflow regression to distinguish rendered
  reading span changes from canonical reading revisions. No pager is added.

- An explicitly authorized local reader can go to a validated source
  position without modifying its content, appearance, or controls.

- The foreground reader accepts an explicit typed local appearance edit at
  the current revision. Invalid, stale and no-op edits leave it unchanged.

- A trusted host can refresh an open Flutter reader's appearance for the
  next exact revision without reopening the cover or changing its anchor.

- A trusted in-process host can explicitly place a local reading anchor and
  update background, font or scale without moving it. No HTTP or voice
  command is added and no reading progress is persisted.

- A trusted local host can explicitly open a read-only excerpt on the actual
  app route. Revocation or backgrounding closes it without resuming or saving.

- Explicit camera capture stops waiting after enumeration or initialization
  failure and offers a return without taking or sending an image.

- Stand-in avatar updates no longer track caption-only refreshes. Playback
  transitions still change the mouth, and captions remain below the avatar.

- A caller-supplied optional reading cover opens the current source anchor
  without adding a content block or changing reading progress.

- The opt-in reading preview positions its layout at a whole grapheme while
  preserving the original scalar anchor and exact excerpt text.

- An explicitly injected review on the temporary draft sheet can display the
  exact fields to keep and remove. Revocation, an unsynced edit or a stale
  revision hides the review; the default app enables no review adapter.
  See [the optional review sheet](runtime/docs/CONFIRMED-FIELD-NARROWING.md#optional-flutter-review-sheet).

- The trusted local host can review the exact fields a proposed draft narrowing
  would retain or remove, without changing the draft or producing confirmation.
  See [confirmed field narrowing](runtime/docs/CONFIRMED-FIELD-NARROWING.md#read-only-review).

## 0.3.0

- The companion Flutter prototype is version 0.18.0+18. This source release
  does not include a production deployment, an iPhone build, or physical-device
  acceptance. The GeoChat integration retains its existing Summon version pin.

- Hearing cannot replace the current open temporary draft with a proposed
  new form. The previous draft stays intact; non-mutating suggestions remain
  available. See the [hearing draft boundary](runtime/docs/HEARING-INTERACTION-GENERATION.md#preserving-an-open-draft).

- If the recording platform ends the stream before the user requests a
  stop, the partial audio is not eligible for send-on-stop.

- A failed microphone stream now requests recorder cancellation without waiting
  for a second user action. Failed audio is discarded and later rounds remain
  independent.

- Microphone captures accumulate packed PCM bytes and avoid converting a
  growable integer list at stop. The WAV format and size limit are unchanged.

- The camera preview rejects oversized photos before reading their payload
  and bounds other reads to the checked size. See the
  [camera capture limit](app/docs/CAMERA-CAPTURE-LIMIT.md).

- A vision-only capture route no longer creates an audio recorder. Explicit
  hearing still checks permission. See [hearing round ownership](app/docs/HEARING-ROUND-OWNERSHIP.md).

- A superseded hearing round cannot return stale PCM or replace the current
  microphone stream. See [hearing round ownership](app/docs/HEARING-ROUND-OWNERSHIP.md).

- A delayed playback completion from an older voice request no longer stops
  a newer one. See [local voice replacement](app/docs/VOICE-REPLACEMENT.md).

- Stand-in idle ticks repaint without replacing the widget or painter on
  each frame. The artwork and timing are unchanged at fixed samples.
  See [idle rendering](app/docs/STANDIN-IDLE-RENDERING.md).

- The temporary form can explicitly discard unsynced local edits and close
  without syncing or saving them. See [explicit draft
  close](app/docs/EXPLICIT-DRAFT-CLOSE.md).

- The local trusted host can retain an explicitly chosen subset of draft
  fields without discarding entered values or saving. See [confirmed field
  narrowing](runtime/docs/CONFIRMED-FIELD-NARROWING.md).

- Expired local sensory observations no longer prepare replies. The final
  scene commit still rechecks expiry and context. See the [real OCR lifecycle
  verification](runtime/docs/VISION-LIFECYCLE.md).

- Legacy offline OCR composites transparent PNGs onto white and does not OCR
  invisible RGB pixels or forward image metadata to the OCR engine.
  See [OCR input normalization](docs/VISION-OCR-INPUT.md).
  This does not change the runtime version or any native capture device support.
- Legacy OCR also avoids redundant full-resolution image copies on upright
  RGB/RGBA inputs and releases the decoded image before invoking Tesseract.

## 0.2.0

- The local scene command can explicitly connect hearing-to-draft generation to a
  trusted local model server, without changing application code. It stays off by
  default and rejects incomplete or invalid configuration before creating state.
- A loopback fixture verifies a recognized note request can produce an empty draft
  only after explicit generation, with no save or speech. See the
  [hearing generation guide](runtime/docs/HEARING-INTERACTION-GENERATION.md).
- No model ships or starts automatically. No outside endpoint, native build,
  or real microphone acceptance is part of this release.

## 0.1.1

- Validate the entire UTF-8 source buffer without allocating a full-source JavaScript
  string. Decode only the selected excerpts. Validation of unselected bytes, entry-point
  contracts, byte offsets, and digests are unchanged.
- Add malformed-tail regressions and a paired benchmark for near-limit source files.
  See the [verification and reproduction guide](docs/UTF8-EXCERPT-VALIDATION.md).
- No change to Flutter, online providers, iPhone delivery, or the network exposure of
  the local runtime.
