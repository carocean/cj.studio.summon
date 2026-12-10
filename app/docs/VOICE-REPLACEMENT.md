# Local voice replacement (Unreleased)

Each load gets a separately owned audio player. Stopping marks its generation
retired, detaches its state stream, and stops and disposes that specific
player. Loading is not a playing event. A new request waits for the backend's
stop operation but not for a separately outstanding acknowledgement from
an old resume request.

A retired resume completion or error cannot issue a global stop against the
newer player. An error on the current generation still invokes cleanup and
propagates. Stop, dispose, permission and scene guards still apply; replacing
audio does not itself authorize another recording or synthesize anything.
This changes no audio file format, microphone permission, or API contract.

From `app/` on the locked Flutter toolchain:

```sh
flutter test test/creature_voice_test.dart test/voice_platform_replacement_test.dart \
  test/route_voice_test.dart test/creature_sense_test.dart test/media_captions_test.dart
```

The tests delay the old resume response under two controlled conditions:
a simulated ownership-aware player and the actual Dart audioplayers adapter
with local method-channel replies. The fixture checks the IDs affected by
stop/dispose, not speaker output or native device scheduling.
