import 'dart:async';
import 'dart:typed_data';

// Exercise the locked record plugin through its OS boundary.
// ignore: depend_on_referenced_packages
import 'package:record_platform_interface/record_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/creature_sense.dart';
import 'package:summon_app/media_captions.dart';
import 'package:summon_app/perception_capture.dart';

import 'creature_sense_test.dart' show FakeVoicePlayer, SenseBackend, tap;

class _NoCamera extends CameraPlatform {
  int enumerations = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async {
    enumerations++;
    return const [];
  }
}

class _Platform extends RecordPlatform {
  int creates = 0, cancels = 0, starts = 0, permissions = 0, disposals = 0;
  int stops = 0, stopFailures = 0, cancelFailures = 0;
  bool permission = true;
  Completer<void>? enteredPermission,
      releasePermission,
      enteredStop,
      releaseStop;
  StreamController<Uint8List>? stream;

  @override
  Future<void> create(String id) async {
    creates++;
  }

  @override
  Future<bool> hasPermission(String id, {bool request = true}) async {
    permissions++;
    enteredPermission?.complete();
    await releasePermission?.future;
    return permission;
  }

  @override
  Future<Stream<Uint8List>> startStream(String id, RecordConfig config) async {
    starts++;
    expect(config.sampleRate, 16000);
    expect(config.numChannels, 1);
    expect(config.encoder, AudioEncoder.pcm16bits);
    stream = StreamController<Uint8List>();
    return stream!.stream;
  }

  @override
  Future<String?> stop(String id) async {
    stops++;
    enteredStop?.complete();
    await releaseStop?.future;
    if (stopFailures > 0) {
      stopFailures--;
      throw StateError('fixture_stop_failed');
    }
    await cancel(id);
    return null;
  }

  Future<void> emit(List<int> bytes) => emitTyped(Uint8List.fromList(bytes));

  Future<void> emitTyped(Uint8List bytes) async {
    stream!.add(bytes);
    // Drain the platform and plugin stream microtasks, no real-time samples.
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> cancel(String id) async {
    cancels++;
    if (cancelFailures > 0) {
      cancelFailures--;
      throw StateError('fixture_cancel_failed');
    }
    final closing = stream;
    stream = null;
    await closing?.close();
  }

  @override
  Future<bool> isRecording(String id) async => stream != null;

  @override
  Stream<RecordState> onStateChanged(String id) => const Stream.empty();

  @override
  Future<void> dispose(String id) async {
    disposals++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Matcher _state(String message) =>
    isA<StateError>().having((e) => e.message, 'message', message);

void main() {
  late RecordPlatform original;
  late _Platform platform;
  PlatformSenseCapture? adapter;
  PlatformSenseCapture capture() => adapter ??= PlatformSenseCapture();

  setUp(() {
    original = RecordPlatform.instance;
    RecordPlatform.instance = platform = _Platform();
    adapter = null;
  });

  tearDown(() async {
    await adapter?.dispose();
    RecordPlatform.instance = original;
  });

  test(
    'unused adapter and superseded request never create an audio recorder',
    () async {
      await capture().cancel();
      final skipped = expectLater(
        capture().startHearing(),
        throwsA(_state('capture_cancelled')),
      );
      await capture().cancel();
      await skipped;
      await capture().dispose();
      expect(
        [
          platform.creates,
          platform.cancels,
          platform.permissions,
          platform.starts,
          platform.disposals,
        ],
        [0, 0, 0, 0, 0],
      );
    },
  );

  testWidgets(
    'vision entry and camera route never allocate an audio recorder',
    (t) async {
      final originalCamera = CameraPlatform.instance;
      final camera = _NoCamera();
      CameraPlatform.instance = camera;
      try {
        final backend = SenseBackend();
        await t.pumpWidget(
          MaterialApp(
            home: CreatureSenseSheet(
              creatureId: 'companion',
              creatureName: '小伴',
              modality: 'vision',
              client: backend.client,
              voicePlayer: FakeVoicePlayer(),
            ),
          ),
        );
        await t.pumpAndSettle();
        await tap(t, 'bound-capture');
        expect(find.byType(CameraCapturePage), findsOneWidget);
        expect(camera.enumerations, 1);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        expect(
          [
            platform.creates,
            platform.cancels,
            platform.permissions,
            platform.starts,
            platform.disposals,
          ],
          [0, 0, 0, 0, 0],
        );
        expect(backend.calls.where((p) => p.endsWith('/sense')), isEmpty);
      } finally {
        CameraPlatform.instance = originalCamera;
      }
    },
  );

  for (final failure in ['stream error', 'stream end', 'stop error']) {
    testWidgets('microphone $failure never submits partial audio', (t) async {
      final backend = SenseBackend()..candidate = null;
      final sent = backend.senseMedia;
      final captions = BoundMediaCaptions();
      Future<void> settle() async {
        for (var i = 0; i < 40; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 16));
          if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              !t.binding.hasScheduledFrame) {
            return;
          }
        }
        fail(
          'control remained busy: starts=${platform.starts} stops=${platform.stops}'
          ' cancels=${platform.cancels} open=${platform.stream != null}',
        );
      }

      Future<void> press(String key) async {
        final button = find.byKey(Key(key));
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pump();
        await settle();
      }

      try {
        await t.pumpWidget(
          MaterialApp(
            home: CreatureSenseSheet(
              creatureId: 'companion',
              creatureName: '小伴',
              modality: 'hearing',
              client: backend.client,
              captions: captions,
              voicePlayer: FakeVoicePlayer(),
            ),
          ),
        );
        await settle();
        await press('bound-send-on-stop');
        await press('bound-capture');
        final errors = t.widgetList<Text>(find.byKey(const Key('bound-error')));
        expect(
          platform.starts,
          1,
          reason: 'errors: ${errors.map((e) => e.data)}',
        );
        final mode = find.byKey(const Key('bound-send-on-stop'));
        expect(t.widget<SwitchListTile>(mode).value, isTrue);
        platform.stream!.add(Uint8List.fromList([11, 12]));
        await t.pump();
        switch (failure) {
          case 'stream end':
            unawaited(platform.stream!.close());
          case 'stream error':
            platform.stream!.addError(StateError('fixture_stream_failed'));
          case 'stop error':
            platform.stopFailures = 1;
        }
        await settle();

        await press('bound-capture');
        expect(
          sent,
          isEmpty,
          reason: 'incomplete WAV is not eligible for auto-send',
        );
        expect(find.byKey(const Key('bound-error')), findsOneWidget);
        expect(find.byKey(const Key('bound-send')), findsNothing);
        expect(captions.visible, isFalse);
        if (failure == 'stop error') {
          expect(platform.stops, 1);
          expect(platform.cancels, greaterThanOrEqualTo(1));
          expect(platform.stream, isNull);
        }
        expect(
          t
              .widget<SwitchListTile>(
                find.byKey(const Key('bound-send-on-stop')),
              )
              .value,
          isFalse,
        );

        await press('bound-capture');
        platform.stream!.add(Uint8List.fromList([51, 52]));
        await t.pump();
        await press('bound-capture');
        expect(sent, isEmpty, reason: 'next round requires explicit send');
        await press('bound-send');
        expect(sent, hasLength(1));
        expect(sent.single.sublist(44), [51, 52]);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await settle();
        captions.dispose();
      }
    });
  }

  test(
    'concurrent starts never authorize two rounds against one recorder',
    () async {
      final old = expectLater(
        capture().startHearing(),
        throwsA(_state('capture_cancelled')),
      );
      await capture().startHearing();
      await old;
      expect(platform.creates, 1);
      expect(platform.cancels, 0);
      expect(platform.permissions, 1);
      expect(platform.starts, 1);
      await platform.emit([11, 12]);
      final media = await capture().stopHearing();
      expect(media!.mimeType, 'audio/wav');
      expect(media.bytes.sublist(44), [11, 12]);
    },
  );

  test(
    'replacement invalidates a stop already awaiting native completion',
    () async {
      await capture().startHearing();
      await platform.emit([1, 2]);
      platform.enteredStop = Completer<void>();
      platform.releaseStop = Completer<void>();
      final old = expectLater(
        capture().stopHearing(),
        throwsA(_state('capture_cancelled')),
      );
      await platform.enteredStop!.future;
      final replacement = capture().startHearing();
      await platform.emit([3, 4]);
      platform.releaseStop!.complete();
      await replacement;
      await old;
      platform.enteredStop = platform.releaseStop = null;
      await platform.emit([21, 22]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [21, 22]);
    },
  );

  test(
    'disposing during the permission prompt cannot start recording',
    () async {
      platform.enteredPermission = Completer<void>();
      platform.releasePermission = Completer<void>();
      final start = expectLater(
        capture().startHearing(),
        throwsA(_state('capture_cancelled')),
      );
      await platform.enteredPermission!.future;
      final closing = capture().dispose();
      platform.releasePermission!.complete();
      await closing;
      await start;
      expect(platform.starts, 0);
      await expectLater(
        capture().startHearing(),
        throwsA(_state('capture_disposed')),
      );
      await capture().dispose();
      expect(platform.disposals, 1);
    },
  );

  test(
    'typed accumulation preserves reused chunk contents at exactly 15 seconds',
    () async {
      const pcmLength = 480000;
      const chunkLength = 3199; // Deliberately cross PCM sample boundaries.
      final buffer = Uint8List(chunkLength);
      int sampleByte(int index) => (index ^ (index >> 5) ^ (index >> 13)) & 255;
      await capture().startHearing();
      for (var offset = 0; offset < pcmLength; offset += chunkLength) {
        final remaining = pcmLength - offset;
        final size = remaining < buffer.length ? remaining : buffer.length;
        for (var i = 0; i < size; i++) {
          buffer[i] = sampleByte(offset + i);
        }
        await platform.emitTyped(Uint8List.sublistView(buffer, 0, size));
      }
      buffer.fillRange(
        0,
        buffer.length,
        255,
      ); // Last platform view must also be copied.
      final media = (await capture().stopHearing())!;
      expect(media.mimeType, 'audio/wav');
      expect(media.bytes.length, 44 + pcmLength);
      final header = ByteData.sublistView(media.bytes);
      expect(header.getUint32(4, Endian.little), pcmLength + 36);
      expect(header.getUint32(24, Endian.little), 16000);
      expect(header.getUint16(34, Endian.little), 16);
      expect(header.getUint32(40, Endian.little), pcmLength);
      for (var i = 0; i < pcmLength; i++) {
        if (media.bytes[44 + i] != sampleByte(i)) {
          fail('PCM differs at byte $i');
        }
      }
    },
  );

  test(
    'native stop error cancels an open recorder before reporting failure',
    () async {
      await capture().startHearing();
      await platform.emit([1, 2]);
      platform.stopFailures = 1;
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('fixture_stop_failed')),
      );
      expect(platform.cancels, 1);
      expect(platform.stream, isNull);
      await capture().startHearing();
      await platform.emit([31, 32]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [31, 32]);
    },
  );

  test(
    'stop error is preserved when best-effort native cancel fails',
    () async {
      await capture().startHearing();
      await platform.emit([1, 2]);
      platform.stopFailures = platform.cancelFailures = 1;
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('fixture_stop_failed')),
      );
      final rollbackAttempts = platform.cancels;
      // Do not let a missing rollback leak a simulated error into tearDown.
      platform.cancelFailures = 0;
      expect(rollbackAttempts, 1);
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('audio_capture_failed_or_limit')),
      );
      await capture().startHearing();
      await platform.emit([41, 42]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [41, 42]);
    },
  );

  test('a PCM stream error cancels without another user action', () async {
    await capture().startHearing();
    await platform.emit([1, 2]);
    final old = platform.stream!;
    old.addError(StateError('fixture_stream_failed'));
    old.addError(StateError('fixture_duplicate_error'));
    await Future<void>.delayed(Duration.zero);
    expect(platform.cancels, 1);
    expect(platform.stream, isNull);
    expect(platform.stops, 0);
    await expectLater(
      capture().stopHearing(),
      throwsA(_state('audio_capture_failed_or_limit')),
    );
    expect(platform.stops, 0);
    await capture().startHearing();
    await platform.emit([51, 52]);
    expect((await capture().stopHearing())!.bytes.sublist(44), [51, 52]);
  });

  test(
    'failed error cleanup still allows explicit stop and rejects partial audio',
    () async {
      await capture().startHearing();
      await platform.emit([1, 2]);
      platform.cancelFailures = 1;
      platform.stream!.addError(StateError('fixture_stream_failed'));
      await Future<void>.delayed(Duration.zero);
      expect(platform.cancels, 1);
      expect(platform.stream, isNotNull);
      await platform.emit([3, 4]);
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('audio_capture_failed_or_limit')),
      );
      expect(platform.stops, 1);
      expect(platform.stream, isNull);
    },
  );

  test(
    'a retired error cannot cancel a queued replacement recording',
    () async {
      await capture().startHearing();
      final oldStream = platform.stream!;
      platform.enteredStop = Completer<void>();
      platform.releaseStop = Completer<void>();
      final old = expectLater(
        capture().stopHearing(),
        throwsA(_state('capture_cancelled')),
      );
      await platform.enteredStop!.future;
      final replacement = capture().startHearing();
      oldStream.addError(StateError('fixture_retired_error'));
      await Future<void>.delayed(Duration.zero);
      expect(platform.cancels, 0);
      platform.releaseStop!.complete();
      await replacement;
      await old;
      platform.enteredStop = platform.releaseStop = null;
      await platform.emit([61, 62]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [61, 62]);
    },
  );

  test(
    'an odd final byte fails and is not carried into the next recording',
    () async {
      await capture().startHearing();
      await platform.emit([0xee]);
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('audio_capture_failed_or_limit')),
      );
      await capture().startHearing();
      await platform.emit([31]);
      await platform.emit([32]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [31, 32]);
    },
  );

  test(
    'denial and oversized PCM recover without leaking partial audio',
    () async {
      platform.permission = false;
      await expectLater(
        capture().startHearing(),
        throwsA(_state('microphone_permission_denied')),
      );
      expect(platform.starts, 0);
      platform.permission = true;
      await capture().startHearing();
      await platform.emit(Uint8List(480000));
      await platform.emit([0xee]);
      await expectLater(
        capture().stopHearing(),
        throwsA(_state('audio_capture_failed_or_limit')),
      );
      await capture().startHearing();
      await platform.emit([31, 32]);
      expect((await capture().stopHearing())!.bytes.sublist(44), [31, 32]);
    },
  );
}
