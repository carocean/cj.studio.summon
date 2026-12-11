# Perception route lifecycle (v0.4.0)

The perception workbench starts hearing only after the user chooses to record.
When another Flutter route takes over, a pending permission/start, an active
recording, an in-flight stop, or unsent audio is retired. This cancels the
recording deadline and invokes native cancellation. A late result cannot make
the covered route show a send control or pop the new route. Returning requires
starting a new recording. A request the user already sent is not recalled.

Run `flutter test test/perception_test.dart test/platform_sense_capture_test.dart`
from `app/`. Widget tests navigate the real perception UI with injected capture
and HTTP boundaries, not a real microphone or backend. Native OS permission and
hardware-release behavior still require device testing.

## Avatar hearing and turn-taking

The bound hearing page also retires its unsent round when another route
becomes current. In the optional send-on-stop mode, a late stop cannot send
the retired recording. Returning preserves the new route's history but
requires closing and reopening hearing before recording again. This does not
cancel a request already sent for processing, alter confirmation receipts, or
treat the camera's intentional child route as a hearing interruption.

Run `flutter test test/turn_mode_test.dart test/spoken_creature_test.dart
test/hearing_interaction_test.dart` from `app/` to exercise hearing, existing
receipt reconciliation, and hearing-to-form navigation. Synthetic capture and
process responses are not device or live recognition validation.
