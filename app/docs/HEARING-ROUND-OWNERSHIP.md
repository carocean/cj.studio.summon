# Hearing round ownership

The same recorder is reused, but an asynchronous operation belongs to one
hearing round. Starting another round, cancelling, or disposing invalidates
the previous round at the point of the request. Platform commands run in order;
an invalidated permission/start/stop result is not accepted as a current result.
PCM callbacks from an invalidated round are ignored, and the buffer is cleared
on invalidation. A current round still requires microphone permission and
returns the same mono 16 kHz PCM16 WAV. The 480,000-byte capture bound remains
in force; an overflow discards the take rather than returning partial audio.

Run `flutter test test/platform_sense_capture_test.dart` from `app/` after
installing the locked dependencies. The test invokes the Dart `record` wrapper
against a controlled platform substitute: overlapping starts, replacement
during stop, disposal during the permission prompt, denial, size limit and
successful restart. No microphone, native permission UI, AVAudioSession route,
or recording latency is tested. Invalidating a round discards its bytes in the
app immediately; native release may still await an outstanding platform call.
The change does not send anything to a server or change how sending is authorized.

## No audio allocation on a visual-only path

The first explicit hearing round that is still current creates one audio
recorder, immediately before the existing permission check. Constructing or
closing the adapter, opening the visual camera route, or cancelling a hearing
request before its queued start runs does not create a recorder. Existing
rounds reuse the recorder and release it on adapter disposal. A recording
still requires explicit permission; vision and media sending behavior are
unchanged.

The Flutter regression opens the actual creature-bound vision sheet and
camera page, with synthetic camera enumeration and an instrumented Dart
record platform. It checks zero audio create, permission, start, cancel and
dispose calls, and no media send. The hearing positive control checks a
single create, no pre-start cancel, successful PCM/WAV and one disposal.
These are counts of calls at the plugin boundary, not a native device
latency or battery measurement.

### Typed microphone buffer (Unreleased)

The audio adapter keeps PCM in a typed byte builder and copies each incoming
chunk before a platform buffer can be reused. At stop it takes the builder's
bytes directly for WAV framing, instead of converting a growable integer list.
The exact 480,000-byte ceiling (15 seconds of mono 16 kHz PCM16), odd trailing
byte rejection and capture-round invalidation rules are unchanged. Tests pass
reused mutable platform buffers across sample boundaries and compare every
WAV payload byte; they also check recovery after an odd or oversized capture.
These tests do not measure native microphone or ASR performance.

### Stream errors (Unreleased)

A microphone stream error discards the pending samples and requests recorder
cancellation through the existing queue. Repeat errors from that capture are
coalesced. A stale error cannot cancel a newer capture. If the platform rejects
cancellation, an explicit stop or subsequent lifecycle action can still release
the recorder, but the failed capture cannot produce a WAV. The adapter tests
use the pinned recording plugin with a controlled platform stream; they do not
assert an OS microphone indicator, hardware release time, or ASR behavior.

### Unexpected end of microphone input (Unreleased)

If the platform ends a recording stream before the adapter starts a requested
stop, the adapter treats the capture as incomplete. It uses the same cleanup
path as a stream error. The stream close during an ordinary requested stop
still lets the adapter return a complete recording. The creature's hearing
panel clears the failed round and its send-on-stop opt-in; a new capture can
be manually sent. An app widget test runs the hearing panel through the
pinned Dart recorder and a synthetic platform stream, checking requests and
the new WAV payload. It does not simulate physical capture or ASR.
