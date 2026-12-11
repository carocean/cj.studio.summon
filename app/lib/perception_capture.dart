import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import 'perception_files.dart';

class CapturedSense {
  const CapturedSense(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

abstract class SenseCapture {
  Future<CapturedSense?> photograph(BuildContext context);
  Future<void> startHearing();
  Future<CapturedSense?> stopHearing();
  Future<void> cancel();
  Future<void> dispose();
}

/// Actual platform adapters. Widget fakes do not validate device hardware.
class PlatformSenseCapture implements SenseCapture {
  // A vision-only or unopened route must not allocate a native audio recorder.
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _stream;
  // Copy incoming chunks immediately: a platform may reuse its byte buffer.
  // Keep only packed bytes and transfer them without a full conversion.
  final _pcm = BytesBuilder(copy: true);
  static const _maxPcmBytes = 480000;
  bool _failed = false, _disposed = false;
  int _generation = 0;
  int? _stoppingGeneration;
  Future<void> _pending = Future<void>.value();
  Future<void>? _disposal;

  // The plugin serializes individual calls, not our multi-step capture rounds.
  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  int _invalidate() {
    _pcm.clear();
    return ++_generation;
  }

  bool _owns(int generation) => !_disposed && generation == _generation;

  void _checkOwner(int generation) {
    if (!_owns(generation)) throw StateError('capture_cancelled');
  }

  Future<void> _detach() async {
    final old = _stream;
    _stream = null;
    await old?.cancel();
  }

  void _failRecording(int generation, AudioRecorder recorder) {
    if (!_owns(generation) || _failed) return;
    _failed = true;
    _pcm.clear();
    // Serialize teardown with stop/replacement; repeated errors from this
    // stream should not enqueue repeated native cancellations.
    unawaited(
      _enqueue(() async {
        if (!_owns(generation) || _stream == null) return;
        await recorder.cancel();
        await _detach();
      }).catchError((_) {
        // If cancellation failed, an explicit stop or later lifecycle action
        // can still clean up the recorder. Failed bytes never become a WAV.
      }),
    );
  }

  @override
  Future<CapturedSense?> photograph(BuildContext context) =>
      Navigator.of(context).push<CapturedSense>(
        MaterialPageRoute(builder: (_) => const CameraCapturePage()),
      );

  @override
  Future<void> startHearing() {
    if (_disposed) return Future<void>.error(StateError('capture_disposed'));
    final generation = _invalidate();
    return _enqueue(() async {
      _checkOwner(generation);
      await _detach();
      await _recorder?.cancel();
      _checkOwner(generation);
      final recorder = _recorder ??= AudioRecorder();
      final permitted = await recorder.hasPermission();
      _checkOwner(generation);
      if (!permitted) throw StateError('microphone_permission_denied');

      final source = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      // A superseding start, cancellation or disposal is already queued.
      _checkOwner(generation);
      _failed = false;
      _stream = source.listen(
        (chunk) {
          if (!_owns(generation) || _failed) return;
          // 15 seconds at 16kHz, mono signed PCM16.
          if (chunk.length > _maxPcmBytes - _pcm.length) {
            _failRecording(generation, recorder);
          } else {
            _pcm.add(chunk);
          }
        },
        onError: (_) => _failRecording(generation, recorder),
        onDone: () {
          // The plugin closes the stream during an explicit stop as well as
          // when the platform ends independently. Only the latter fails.
          if (_stoppingGeneration != generation) {
            _failRecording(generation, recorder);
          }
        },
      );
    });
  }

  @override
  Future<CapturedSense?> stopHearing() {
    final generation = _generation;
    return _enqueue(() async {
      _checkOwner(generation);
      final recorder = _recorder;
      if (_stream == null || recorder == null) {
        throw StateError('audio_capture_failed_or_limit');
      }
      _stoppingGeneration = generation;
      try {
        try {
          await recorder.stop();
        } catch (_) {
          // A failed native stop may have left the recorder active. Reject
          // any tail samples before trying to cancel the same serialized round.
          _failed = true;
          _pcm.clear();
          try {
            await recorder.cancel();
          } catch (_) {
            // Keep the original stop error; no media can leave this round.
          }
          try {
            await _detach();
          } catch (_) {
            // Detaching must not replace the original native stop error.
          }
          rethrow;
        }
        _checkOwner(generation);
        if (_failed || _pcm.isEmpty || _pcm.length.isOdd) {
          throw StateError('audio_capture_failed_or_limit');
        }
        return CapturedSense(pcm16Wav(_pcm.takeBytes()), 'audio/wav');
      } finally {
        // A replacement cannot begin until this operation has finished.
        _stoppingGeneration = null;
        _pcm.clear();
        await _detach();
      }
    });
  }

  @override
  Future<void> cancel() {
    if (_disposed) return _disposal ?? Future<void>.value();
    _invalidate();
    return _enqueue(() async {
      await _detach();
      await _recorder?.cancel();
    });
  }

  @override
  Future<void> dispose() {
    if (_disposed) return _disposal!;
    _disposed = true;
    _invalidate();
    return _disposal = _enqueue(() async {
      final recorder = _recorder;
      _recorder = null;
      try {
        await _detach();
        await recorder?.cancel();
      } finally {
        await recorder?.dispose();
      }
    });
  }
}

Uint8List pcm16Wav(Uint8List pcm) {
  final bytes = Uint8List(44 + pcm.length);
  final view = ByteData.sublistView(bytes);
  void tag(int at, String value) {
    bytes.setRange(at, at + value.length, value.codeUnits);
  }

  tag(0, 'RIFF');
  view.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, 1, Endian.little);
  view.setUint32(24, 16000, Endian.little);
  view.setUint32(28, 32000, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  view.setUint32(40, pcm.length, Endian.little);
  bytes.setRange(44, bytes.length, pcm);
  return bytes;
}

/// Injectable boundary for testing actual camera-page asynchronous lifecycle.
abstract class CameraSession {
  Future<void> initialize();
  Future<XFile> takePicture();
  Widget preview();
  Future<void> dispose();
}

class _PlatformCameraSession implements CameraSession {
  _PlatformCameraSession(CameraDescription description)
    : controller = CameraController(
        description,
        ResolutionPreset.medium,
        enableAudio: false,
      );
  final CameraController controller;
  @override
  Future<void> initialize() => controller.initialize();
  @override
  Future<XFile> takePicture() => controller.takePicture();
  @override
  Widget preview() => CameraPreview(controller);
  @override
  Future<void> dispose() => controller.dispose();
}

CameraSession _createCameraSession(CameraDescription description) =>
    _PlatformCameraSession(description);

class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({
    super.key,
    this.loadCameras = availableCameras,
    this.createSession = _createCameraSession,
  });
  final Future<List<CameraDescription>> Function() loadCameras;
  final CameraSession Function(CameraDescription) createSession;
  @override
  State<CameraCapturePage> createState() => _CameraCapturePageState();
}

class _PhotoMetadataTimeout implements Exception {
  const _PhotoMetadataTimeout();
}

class _PhotoStreamTimeout implements Exception {
  const _PhotoStreamTimeout();
}

class _CameraCapturePageState extends State<CameraCapturePage>
    with WidgetsBindingObserver {
  CameraSession? _session;
  ModalRoute<dynamic>? _route;
  final Set<CameraSession> _released = {};
  String? _error;
  bool _taking = false, _abandoned = false, _ready = false;
  bool _initializationFailed = false;
  String? _timeoutNotice;
  static const _setupTimeout = Duration(seconds: 15);
  static const _captureTimeout = Duration(seconds: 15);
  static const _metadataTimeout = Duration(seconds: 15);
  static const _streamTimeout = Duration(seconds: 15);
  bool get _active => mounted && !_abandoned && (_route?.isCurrent ?? true);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  void _release(CameraSession? session) {
    if (session == null || !_released.add(session)) return;
    // Start disposal immediately, including a pending initialization. Native
    // camera plugins can defer hardware teardown until initialization settles.
    unawaited(session.dispose().catchError((_) {}));
  }

  void _retire() {
    _abandoned = true;
    _ready = false;
    _release(_session);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    // Another surface now owns the screen. Do not pop it or reopen this
    // capture when the camera route becomes current again.
    if (_route?.isCurrent == false) _retire();
  }

  void _abandon() {
    if (_abandoned) return;
    _retire();
    if (mounted) {
      setState(() {});
      if (_route?.isCurrent ?? true) Navigator.of(context).maybePop();
    }
  }

  Future<void> _initialize() async {
    CameraSession? session;
    try {
      final cameras = await widget.loadCameras().timeout(_setupTimeout);
      if (!_active) return; // Never create a camera from late enumeration.
      if (cameras.isEmpty) throw StateError('no_camera');
      final camera =
          cameras
              .where((c) => c.lensDirection == CameraLensDirection.back)
              .firstOrNull ??
          cameras.first;
      session = widget.createSession(camera);
      _session = session; // Own it before the first initialization await.
      await session.initialize().timeout(_setupTimeout);
      if (!_active) {
        _release(session);
        return;
      }
      setState(() => _ready = true);
    } catch (_) {
      _release(session);
      if (_active) {
        setState(() {
          _ready = false;
          _initializationFailed = true;
        });
      }
    }
  }

  static const _maxPhotoBytes = 4 * 1024 * 1024;

  Future<int> _boundedPhotoLength(XFile file) => file.length().timeout(
    _metadataTimeout,
    onTimeout: () => throw const _PhotoMetadataTimeout(),
  );

  Future<int> _collectPhoto(XFile file, Uint8List buffer) async {
    final chunks = StreamIterator(file.openRead(0, buffer.length));
    Future<int> collect() async {
      var offset = 0;
      while (await chunks.moveNext()) {
        if (!_active) return offset;
        final chunk = chunks.current;
        if (chunk.length > buffer.length - offset) {
          throw StateError('size_changed');
        }
        buffer.setRange(offset, offset + chunk.length, chunk);
        offset += chunk.length;
      }
      return offset;
    }

    try {
      // One deadline for the whole read, including completion of the stream.
      return await collect().timeout(
        _streamTimeout,
        onTimeout: () => throw const _PhotoStreamTimeout(),
      );
    } finally {
      // Some platform streams cannot finish cancellation immediately. Do not
      // make the UI or the file cleanup wait for the underlying producer.
      unawaited(chunks.cancel().catchError((_) {}));
    }
  }

  void _showTimeout(CameraSession session, String notice) {
    if (!_active) return;
    _release(session);
    setState(() {
      _error = null;
      _ready = false;
      _taking = false;
      _timeoutNotice = notice;
    });
  }

  Future<void> _take() async {
    final session = _session;
    if (!_active || !_ready || _taking || session == null) return;
    setState(() => _taking = true);
    try {
      // A Dart deadline does not cancel the platform operation. Keep a
      // handler on that operation so a late temporary file is still removed.
      var timedOut = false;
      final file = await session
          .takePicture()
          .then<XFile?>((file) async {
            if (!timedOut) return file;
            await removeCaptureTemporaryFile(file.path);
            return null;
          })
          .timeout(
            _captureTimeout,
            onTimeout: () {
              timedOut = true;
              return null;
            },
          );
      if (file == null) {
        _showTimeout(session, '拍摄等待超时。请返回后重新打开相机。');
        return;
      }
      late Uint8List bytes;
      try {
        if (!_active) return;
        final size = await _boundedPhotoLength(file);
        if (!_active) return;
        if (size > _maxPhotoBytes) throw StateError('image_too_large');
        if (size <= 0) throw StateError('empty_image');
        // Bound the read itself, not just the accepted result. On web the
        // range is sliced before it is materialized into an array buffer.
        final buffer = Uint8List(size);
        final offset = await _collectPhoto(file, buffer);
        if (!_active) return;
        if (offset != size || await _boundedPhotoLength(file) != size) {
          throw StateError('size_changed');
        }
        bytes = buffer;
      } on _PhotoMetadataTimeout {
        // The platform probe may settle later. Leave the preview closed and
        // let cleanup run without keeping the camera page stuck.
        _showTimeout(session, '读取照片超时。请返回后重新打开相机。');
        return;
      } on _PhotoStreamTimeout {
        _showTimeout(session, '读取照片超时。请返回后重新打开相机。');
        return;
      } finally {
        await removeCaptureTemporaryFile(file.path);
      }
      if (!_active) return;
      final jpeg = bytes.length > 3 && bytes[0] == 255 && bytes[1] == 216;
      final png = bytes.length > 8 && bytes[0] == 137 && bytes[1] == 80;
      if (!jpeg && !png) throw StateError('unsupported_image_format');
      if (!mounted || _abandoned || _route?.isCurrent == false) return;
      _retire();
      Navigator.pop(
        context,
        CapturedSense(bytes, jpeg ? 'image/jpeg' : 'image/png'),
      );
    } catch (_) {
      if (_active) {
        setState(() {
          _error = '拍摄失败或图像超限，请重试。';
          _taking = false;
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden ||
        (state == AppLifecycleState.inactive && _ready)) {
      _abandon();
    }
    // A transient inactive permission dialog while initializing is not consent
    // to stop; paused/hidden/detached still abandon pending initialization.
  }

  @override
  void dispose() {
    _retire();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<CapturedSense?>(
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) _retire();
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('视觉采集 · 仅本次拍摄')),
      body: SafeArea(
        child: Column(
          children: [
            if (_error != null) Text(_error!),
            Expanded(
              child: _abandoned
                  ? const Center(child: Text('相机已关闭'))
                  : _timeoutNotice != null
                  ? Center(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _timeoutNotice!,
                          key: const Key('camera-unavailable'),
                        ),
                      ),
                    )
                  : _initializationFailed
                  ? Center(
                      child: Semantics(
                        liveRegion: true,
                        child: const Text(
                          '无法启用相机。请检查权限、设备及 HTTPS/localhost 环境。',
                          key: Key('camera-unavailable'),
                        ),
                      ),
                    )
                  : !_ready
                  ? const Center(child: Text('正在请求相机权限…'))
                  : _session!.preview(),
            ),
            const Text('拍摄后仍需明确发送。退出即请求关闭相机，不持续监视。'),
            if ((_initializationFailed || _timeoutNotice != null) &&
                !_abandoned)
              TextButton(
                key: const Key('camera-return'),
                onPressed: _abandon,
                child: const Text('返回'),
              )
            else
              FilledButton(
                key: const Key('camera-take'),
                onPressed: !_ready || _abandoned || _taking ? null : _take,
                child: const Text('拍摄并预览'),
              ),
          ],
        ),
      ),
    ),
  );
}
