# Summon runtime changelog

This tracks versions of `runtime/`. The legacy server and microkernel lab retain their
own package versions. Read release documentation from the same Git tag as the code.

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
