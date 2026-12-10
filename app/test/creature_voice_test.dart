import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:summon_app/creature_voice.dart';
import 'package:summon_app/voice_source_io.dart';

class PlaybackBackend implements VoicePlaybackBackend {
  final loaded = Completer<void>();
  int resumes = 0, stops = 0, disposals = 0;
  @override
  Future<void> load(Uint8List data) => loaded.future;
  @override
  Future<void> resume() async {
    resumes++;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

// Each load owns a separate simulated player, like the native adapter. A
// retired player may finish its platform Future, but is no longer playable.
class TwoVoiceBackend implements VoicePlaybackBackend, ObservableVoicePlayback {
  final _events = StreamController<VoicePlaybackPhase>.broadcast(sync: true);
  final oldResumeStarted = Completer<void>();
  final finishOldResume = Completer<void>();
  final retired = <int>[];
  int? current, audible;
  int stops = 0;

  @override
  Stream<VoicePlaybackPhase> get playbackStates => _events.stream;

  @override
  Future<void> load(Uint8List wav) async => current = wav.single;

  @override
  Future<void> resume() async {
    final player = current!;
    if (player == 1) {
      oldResumeStarted.complete();
      await finishOldResume.future;
    }
    if (player == current) {
      audible = player;
      _events.add(VoicePlaybackPhase.playing);
    }
  }

  @override
  Future<void> stop() async {
    stops++;
    final player = current;
    if (player != null) retired.add(player);
    current = audible = null;
    _events.add(VoicePlaybackPhase.stopped);
  }

  @override
  Future<void> dispose() => _events.close();
}

void main() {
  test('late old resume cannot stop a newer explicitly started voice', () async {
    final b = TwoVoiceBackend();
    final p = GenerationVoicePlayer(backend: b);
    final phases = <VoicePlaybackPhase>[];
    final sub = p.playbackStates.listen(phases.add);
    final old = p.play(Uint8List.fromList([1]));
    await b.oldResumeStarted.future;

    // A new authorized request should not be blocked by the old native Future.
    await p.play(Uint8List.fromList([2]));
    expect(b.audible, 2);
    expect(b.retired, [1]);
    final before = b.stops;
    b.finishOldResume.complete();
    await old;

    expect(b.stops, before);
    expect(b.audible, 2);
    expect(phases.last, VoicePlaybackPhase.playing);
    await p.stop();
    expect(b.audible, isNull);
    expect(b.retired, [1, 2]);
    await sub.cancel();
    await p.dispose();
  });

  test('a late resume error belongs to the retired player only', () async {
    final b = TwoVoiceBackend();
    final p = GenerationVoicePlayer(backend: b);
    final old = p.play(Uint8List.fromList([1]));
    final oldIsInert = expectLater(old, completes);
    await b.oldResumeStarted.future;
    await p.play(Uint8List.fromList([2]));
    final before = b.stops;
    b.finishOldResume.completeError(StateError('retired native player'));
    await oldIsInert;
    expect(b.audible, 2);
    expect(b.stops, before);
    await p.dispose();
  });

  test('explicit stop retires pending voice without later playback', () async {
    final b = TwoVoiceBackend();
    final p = GenerationVoicePlayer(backend: b);
    final phases = <VoicePlaybackPhase>[];
    final sub = p.playbackStates.listen(phases.add);
    final old = p.play(Uint8List.fromList([1]));
    await b.oldResumeStarted.future;
    await p.stop();
    expect(b.retired, [1]);
    b.finishOldResume.complete();
    await old;
    expect(b.audible, isNull);
    expect(phases, isNot(contains(VoicePlaybackPhase.playing)));
    await sub.cancel();
    await p.dispose();
  });

  test('stop while preparing audio suppresses later resume', () async {
    final b = PlaybackBackend();
    final p = GenerationVoicePlayer(backend: b);
    final pending = p.play(Uint8List(2));
    await Future<void>.delayed(Duration.zero);
    await p.stop();
    b.loaded.complete();
    await pending;
    expect(b.resumes, 0);
    await p.dispose();
  });
  test(
    'dispose while loading never resumes and future play is inert',
    () async {
      final b = PlaybackBackend();
      final p = GenerationVoicePlayer(backend: b);
      final pending = p.play(Uint8List(2));
      await Future<void>.delayed(Duration.zero);
      await p.dispose();
      b.loaded.complete();
      await pending;
      await p.play(Uint8List(2));
      expect(b.resumes, 0);
      expect(b.disposals, 1);
    },
  );
  test(
    'native voice source uses owned temporary file and deletes it',
    () async {
      final source = await prepareVoiceSource(Uint8List.fromList([1, 2, 3]));
      final path = (source.source as DeviceFileSource).path;
      expect(await File(path).readAsBytes(), [1, 2, 3]);
      if (Platform.isLinux) {
        final stat = await Process.run('stat', [
          '-c',
          '%a',
          source.directory.path,
        ]);
        expect(stat.exitCode, 0);
        expect((stat.stdout as String).trim(), '700');
      }
      await source.clear();
      expect(await File(path).exists(), isFalse);
    },
  );
  test('load failure stops backend and never resumes', () async {
    final b = PlaybackBackend();
    final p = GenerationVoicePlayer(backend: b);
    final pending = p.play(Uint8List(2));
    await Future<void>.delayed(Duration.zero);
    final check = expectLater(pending, throwsStateError);
    b.loaded.completeError(StateError('load failed'));
    await check;
    expect(b.resumes, 0);
    expect(b.stops, 2);
    await p.dispose();
  });
}
