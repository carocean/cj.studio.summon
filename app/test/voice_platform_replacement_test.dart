import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:summon_app/creature_voice.dart';
import 'package:summon_app/perception_capture.dart' show pcm16Wav;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real voice adapter isolates late acknowledgements by player ID',
    () async {
      const playerChannel = MethodChannel('xyz.luan/audioplayers');
      const globalChannel = MethodChannel('xyz.luan/audioplayers.global');
      const codec = StandardMethodCodec();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final eventChannels = <MethodChannel>[];
      final created = <String>[], disposed = <String>[], stopped = <String>[];
      final oldReachedResume = Completer<void>(),
          oldResumeReply = Completer<void>();

      void mock(
        MethodChannel channel,
        Future<Object?> Function(MethodCall) handler,
      ) {
        messenger.setMockMethodCallHandler(channel, handler);
      }

      mock(globalChannel, (_) async => null);
      mock(
        const MethodChannel('xyz.luan/audioplayers.global/events'),
        (_) async => null,
      );
      mock(playerChannel, (call) async {
        final args = call.arguments as Map;
        final playerId = args['playerId'] as String;
        switch (call.method) {
          case 'create':
            created.add(playerId);
            final events = MethodChannel(
              'xyz.luan/audioplayers/events/$playerId',
            );
            eventChannels.add(events);
            mock(events, (_) async => null);
          case 'setSourceUrl':
            await messenger.handlePlatformMessage(
              'xyz.luan/audioplayers/events/$playerId',
              codec.encodeSuccessEnvelope({
                'event': 'audio.onPrepared',
                'value': true,
              }),
              (_) {},
            );
          case 'resume':
            if (playerId == created.first) {
              oldReachedResume.complete();
              await oldResumeReply.future;
            }
          case 'stop':
            stopped.add(playerId);
          case 'dispose':
            disposed.add(playerId);
          case 'getCurrentPosition':
            return 0;
        }
        return null;
      });

      final voice = GenerationVoicePlayer();
      final phases = <VoicePlaybackPhase>[];
      final states = voice.playbackStates.listen(phases.add);
      const timeout = Duration(seconds: 6);
      try {
        final oldPlay = voice.play(pcm16Wav(Uint8List.fromList([1, 0])));
        final oldInert = expectLater(oldPlay, completes);
        await oldReachedResume.future.timeout(timeout);
        final playing = voice.playbackStates.firstWhere(
          (phase) => phase == VoicePlaybackPhase.playing,
        );
        await voice.play(pcm16Wav(Uint8List.fromList([2, 0]))).timeout(timeout);
        await playing.timeout(timeout);
        expect(created, hasLength(2));
        expect(disposed, [created.first]);
        expect(phases.last, VoicePlaybackPhase.playing);

        final before = List<String>.of(stopped);
        oldResumeReply.complete();
        await oldInert.timeout(timeout);
        expect(stopped, before);
        expect(disposed, [created.first]);
        expect(phases.last, VoicePlaybackPhase.playing);

        await voice.stop().timeout(timeout);
        expect(disposed, created);
        expect(phases.last, VoicePlaybackPhase.stopped);
      } finally {
        if (!oldResumeReply.isCompleted) oldResumeReply.complete();
        await states.cancel();
        await voice.dispose();
        for (final channel in [
          playerChannel,
          globalChannel,
          const MethodChannel('xyz.luan/audioplayers.global/events'),
          ...eventChannels,
        ]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      }
    },
  );
}
