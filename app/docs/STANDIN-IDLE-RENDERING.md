# Stand-in idle rendering (v0.4.0)

Idle ticks invalidate the existing custom painter directly, instead of
constructing a new paint widget and painter on each tick. The painter reads one
phase per paint. Actual speaking-state and lifecycle changes still rebuild its
configuration. The six-second cycle, artwork, reduced-motion behavior and
separate caption placement stay intact.

The regression probe uses the main Summon app in a Linux Flutter widget test:
393 × 852 logical pixels, pixel ratio 1, 720 synthetic frame pumps at 60 Hz
over exactly 12 simulated seconds. It checks widget and painter identities,
and fingerprints raw RGBA at seven fixed phases. A separate test withholds
the local usage-discovery response and verifies the main stand-in is already
present after the first widget pump with no fabricated controls or content.

`flutter test test/standin_idle_probe_test.dart test/creature_home_minimal_test.dart test/media_captions_test.dart`

The tests quantify recurring configuration allocations and verify fixed
visual samples. They do not measure first-raster latency, physical-device
frame timing, GPU time, or energy consumption. Two cycle-end samples must
return to the start image; the timed samples must not all be identical.

### Caption update isolation

The Home avatar listens only for changes to the observed playback boolean.
Recognition text and caption/status updates are rendered separately; they
do not reconstruct the avatar configuration when mouth state is unchanged.
The controlled eight-turn widget probe covers 56 independently pumped events
(recognition, transcript, preparation, playback, repeated playback, completion,
and clearing). The baseline replaced 56 avatar configurations; the candidate
replaced 16, corresponding to the eight playback starts and finishes. This
measures avatar configuration replacements, not frame rate,
CPU, memory, or battery on a device.
