import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'creature_sense_test.dart'
    show SenseBackend, FakeVoicePlayer, mount, tap;
import 'perception_test.dart' show FakeCapture;

class StopFailureVoice extends FakeVoicePlayer {
  @override
  Future<void> stop() async {
    throw StateError('cannot_stop');
  }
}

void main() {
  testWidgets(
    'mode defaults off and each explicit end sends exactly once; no auto next round',
    (t) async {
      final b = SenseBackend()..candidate = null;
      final c = FakeCapture();
      await mount(t, b, c);
      final mode = find.byKey(const Key('bound-send-on-stop'));
      expect(t.widget<SwitchListTile>(mode).value, false);
      await tap(t, 'bound-send-on-stop');
      await tap(t, 'bound-capture');
      expect(t.widget<SwitchListTile>(mode).onChanged, isNull);
      await tap(t, 'bound-capture');
      expect(b.calls.where((v) => v.endsWith('/sense')).length, 1);
      expect(c.starts, 1);
      expect(find.byKey(const Key('bound-send')), findsNothing);
      await tap(t, 'bound-capture');
      await tap(t, 'bound-capture');
      expect(b.calls.where((v) => v.endsWith('/sense')).length, 2);
      expect(c.starts, 2);
    },
  );
  testWidgets(
    'time limit retains preview instead of sending, pending media cannot change mode',
    (t) async {
      final b = SenseBackend()..candidate = null;
      final c = FakeCapture();
      await mount(t, b, c);
      await tap(t, 'bound-send-on-stop');
      await tap(t, 'bound-capture');
      await t.pump(const Duration(seconds: 14));
      await t.pumpAndSettle();
      expect(b.calls.where((v) => v.endsWith('/sense')), isEmpty);
      expect(find.byKey(const Key('bound-send')), findsOneWidget);
      expect(
        t
            .widget<SwitchListTile>(find.byKey(const Key('bound-send-on-stop')))
            .onChanged,
        isNull,
      );
    },
  );
  testWidgets('cancel round and background stop never send; mode clears', (
    t,
  ) async {
    final b = SenseBackend();
    final c = FakeCapture();
    await mount(t, b, c);
    await tap(t, 'bound-send-on-stop');
    await tap(t, 'bound-capture');
    await tap(t, 'bound-cancel-round');
    expect(b.calls.where((v) => v.endsWith('/sense')), isEmpty);
    await tap(t, 'bound-capture');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pumpAndSettle();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(
      t
          .widget<SwitchListTile>(find.byKey(const Key('bound-send-on-stop')))
          .value,
      false,
    );
    expect(b.calls.where((v) => v.endsWith('/sense')), isEmpty);
    expect(c.starts, 2);
  });
  for (final phase in [
    'permission',
    'recording',
    'stopping',
    'stopping-before-frame',
    'unsent',
  ]) {
    testWidgets('covering avatar hearing retires the $phase round', (t) async {
      final b = SenseBackend()..candidate = null;
      final stopping = phase.startsWith('stopping');
      final c = FakeCapture()
        ..startGate = phase == 'permission' ? Completer<void>() : null
        ..stopGate = stopping ? Completer<void>() : null;
      final navigator = GlobalKey<NavigatorState>();
      await mount(t, b, c, navigatorKey: navigator);
      final auto = phase != 'unsent';
      if (auto) await tap(t, 'bound-send-on-stop');
      final button = find.byKey(const Key('bound-capture'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump();
      if (stopping || phase == 'unsent') {
        await t.tap(button);
        await t.pump();
      }
      expect(c.starts, 1);
      if (stopping) expect(c.stops, 1);
      if (phase == 'unsent') {
        expect(find.byKey(const Key('bound-send')), findsOneWidget);
      }
      final cancelCount = c.cancels;
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) =>
                const Scaffold(body: Text('New foreground surface')),
          ),
        ),
      );
      if (phase == 'stopping-before-frame') {
        c.stopGate!.complete();
        await t.idle();
        expect(b.calls.where((p) => p.endsWith('/sense')), isEmpty);
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('New foreground surface'), findsOneWidget);
      c.startGate?.complete();
      if (c.stopGate?.isCompleted == false) c.stopGate!.complete();
      await t.pumpAndSettle();
      expect(b.calls.where((p) => p.endsWith('/sense')), isEmpty);
      expect(c.cancels, greaterThan(cancelCount));
      expect(find.text('New foreground surface'), findsOneWidget);
      navigator.currentState!.pop();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('bound-send')), findsNothing);
      expect(
        t
            .widget<SwitchListTile>(find.byKey(const Key('bound-send-on-stop')))
            .value,
        false,
      );
      expect(c.starts, 1);
      await t.pump(const Duration(seconds: 15));
      expect(c.stops, stopping || phase == 'unsent' ? 1 : 0);
      expect(b.calls.where((p) => p.endsWith('/sense')), isEmpty);
    });
  }
  testWidgets('unknown processing failure cancels mode and never resends', (
    t,
  ) async {
    final b = SenseBackend();
    final c = FakeCapture();
    await mount(t, b, c);
    await tap(t, 'bound-send-on-stop');
    await tap(t, 'bound-capture');
    b.failure = 'authorization_changed';
    await tap(t, 'bound-capture');
    expect(
      t
          .widget<SwitchListTile>(find.byKey(const Key('bound-send-on-stop')))
          .value,
      false,
    );
    expect(b.calls.where((v) => v.endsWith('/sense')).length, 1);
  });
  testWidgets('unconfirmed playback stop prevents microphone capture', (
    t,
  ) async {
    final b = SenseBackend();
    final c = FakeCapture();
    await mount(t, b, c, voicePlayer: StopFailureVoice());
    await tap(t, 'bound-send-on-stop');
    await tap(t, 'bound-capture');
    expect(c.starts, 0);
    expect(
      t
          .widget<SwitchListTile>(find.byKey(const Key('bound-send-on-stop')))
          .value,
      false,
    );
  });
}
