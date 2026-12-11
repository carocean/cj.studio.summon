import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:summon_app/perception_capture.dart';

const camera = CameraDescription(
  name: 'test-back',
  lensDirection: CameraLensDirection.back,
  sensorOrientation: 0,
);

class DelayedCamera implements CameraSession {
  final initialization = Completer<void>();
  final picture = Completer<XFile>();
  int starts = 0, disposals = 0, takes = 0;
  @override
  Future<void> initialize() {
    starts++;
    return initialization.future;
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }

  @override
  Future<XFile> takePicture() {
    takes++;
    return picture.future;
  }

  @override
  Widget preview() => const Text('camera-preview');
}

const byteLimit = 4 * 1024 * 1024;

class DelayedFile extends XFile {
  DelayedFile({this.size = 4, this.followupSize, this.pathOverride})
    : super.fromData(Uint8List(0));

  final int size;
  final int? followupSize;
  final String? pathOverride;
  Future<int>? pendingSize;
  int? stallSizeCheck;
  final read = Completer<Uint8List>();
  int reads = 0, fullReads = 0, sizeChecks = 0;
  int? requestedStart, requestedEnd;

  @override
  String get path => pathOverride ?? super.path;

  @override
  Future<int> length() async {
    sizeChecks++;
    return pendingSize == null ||
            (stallSizeCheck != null && sizeChecks != stallSizeCheck)
        ? (sizeChecks == 1 ? size : followupSize ?? size)
        : await pendingSize!;
  }

  @override
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    reads++;
    requestedStart = start;
    requestedEnd = end;
    final bytes = await read.future;
    // Model a range-limited platform read. Deliberately split the signature.
    final stop = end == null || end > bytes.length ? bytes.length : end;
    if (stop > 0) yield Uint8List.sublistView(bytes, 0, 1);
    if (stop > 1) yield Uint8List.sublistView(bytes, 1, stop);
  }

  @override
  Future<Uint8List> readAsBytes() {
    fullReads++;
    return read.future;
  }
}

class StallingPhotoStream extends DelayedFile {
  StallingPhotoStream() : super(size: 4);

  int cancels = 0;
  late final stream = StreamController<Uint8List>(
    onCancel: () {
      cancels++;
    },
  );

  @override
  Stream<Uint8List> openRead([int? start, int? end]) => stream.stream;
}

Future<void> mount(
  WidgetTester t,
  Future<List<CameraDescription>> Function() load,
  CameraSession Function(CameraDescription) factory,
) async {
  await t.pumpWidget(
    MaterialApp(
      home: CameraCapturePage(loadCameras: load, createSession: factory),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets(
    'camera enumeration timeout stops waiting and rejects late devices',
    (t) async {
      final enumeration = Completer<List<CameraDescription>>();
      var creates = 0;
      await mount(t, () => enumeration.future, (_) {
        creates++;
        return DelayedCamera();
      });
      expect(find.text('正在请求相机权限…'), findsOneWidget);
      await t.pump(const Duration(seconds: 15));
      await t.pump();
      expect(find.text('正在请求相机权限…'), findsNothing);
      expect(find.byKey(const Key('camera-unavailable')), findsOneWidget);
      expect(find.byKey(const Key('camera-take')), findsNothing);
      enumeration.complete([camera]);
      await t.pumpAndSettle();
      expect(creates, 0);
    },
  );

  testWidgets(
    'initialization denial returns from the real route without a capture',
    (t) async {
      final c = DelayedCamera();
      CapturedSense? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                result = await Navigator.of(context).push<CapturedSense>(
                  MaterialPageRoute(
                    builder: (_) => CameraCapturePage(
                      loadCameras: () async => [camera],
                      createSession: (_) => c,
                    ),
                  ),
                );
              },
              child: const Text('打开视觉'),
            ),
          ),
        ),
      );
      await t.tap(find.text('打开视觉'));
      await t.pumpAndSettle();
      c.initialization.completeError(StateError('permission denied'));
      await t.pumpAndSettle();
      expect(find.text('正在请求相机权限…'), findsNothing);
      expect(find.byKey(const Key('camera-unavailable')), findsOneWidget);
      expect(find.byKey(const Key('camera-take')), findsNothing);
      await t.tap(find.byKey(const Key('camera-return')));
      await t.pumpAndSettle();
      expect(find.text('打开视觉'), findsOneWidget);
      expect(result, isNull);
      expect(c.starts, 1);
      expect(c.takes, 0);
      expect(c.disposals, 1);
    },
  );
  testWidgets(
    'closing during enumeration never creates or initializes camera',
    (t) async {
      final enumeration = Completer<List<CameraDescription>>();
      int creates = 0;
      final cameraSession = DelayedCamera();
      await mount(t, () => enumeration.future, (_) {
        creates++;
        return cameraSession;
      });
      await t.pumpWidget(const SizedBox());
      enumeration.complete([camera]);
      await t.pumpAndSettle();
      expect(creates, 0);
      expect(cameraSession.starts, 0);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'closing during initialization disposes pending camera immediately and ignores late completion',
    (t) async {
      final c = DelayedCamera();
      await mount(t, () async => [camera], (_) => c);
      expect(c.starts, 1);
      await t.pumpWidget(const SizedBox());
      expect(c.disposals, 1);
      c.initialization.complete();
      await t.pumpAndSettle();
      expect(c.disposals, 1);
      expect(c.takes, 0);
      expect(t.takeException(), isNull);
    },
  );
  for (final state in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
    testWidgets('$state abandons enumeration and never auto-restarts', (
      t,
    ) async {
      final enumeration = Completer<List<CameraDescription>>();
      int creates = 0;
      await mount(t, () => enumeration.future, (_) {
        creates++;
        return DelayedCamera();
      });
      t.binding.handleAppLifecycleStateChanged(state);
      await t.pump();
      enumeration.complete([camera]);
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(creates, 0);
      expect(find.text('相机已关闭'), findsOneWidget);
    });
  }
  testWidgets(
    'hidden disposes pending initialization; late failure cannot change closed UI',
    (t) async {
      final c = DelayedCamera();
      await mount(t, () async => [camera], (_) => c);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await t.pump();
      expect(c.disposals, 1);
      c.initialization.completeError(StateError('late'));
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('相机已关闭'), findsOneWidget);
      expect(find.textContaining('无法启用相机'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(c.starts, 1);
    },
  );
  testWidgets('hidden removes live preview and disables capture', (t) async {
    final c = DelayedCamera()..initialization.complete();
    await mount(t, () async => [camera], (_) => c);
    await t.pumpAndSettle();
    expect(find.text('camera-preview'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await t.pumpAndSettle();
    expect(c.disposals, 1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.text('camera-preview'), findsNothing);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('camera-take'))).onPressed,
      isNull,
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(c.starts, 1);
  });
  testWidgets('capture deadline closes camera and deletes a late file', (
    t,
  ) async {
    final c = DelayedCamera()..initialization.complete();
    final root = (await t.runAsync(
      () => Directory.systemTemp.createTemp('summon-camera-deadline-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final path = await t.runAsync(
      () => File('${root.path}/late.jpg').writeAsBytes([255, 216, 1, 2]),
    );
    final file = DelayedFile(pathOverride: path!.path);
    await mount(t, () async => [camera], (_) => c);
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump(const Duration(milliseconds: 14999));
    expect(find.text('camera-preview'), findsOneWidget);
    expect(c.disposals, 0);
    await t.pump(const Duration(milliseconds: 1));
    await t.pump();
    expect(find.text('camera-preview'), findsNothing);
    expect(find.byKey(const Key('camera-return')), findsOneWidget);
    expect(find.byKey(const Key('camera-take')), findsNothing);
    expect(c.disposals, 1);

    c.picture.complete(file);
    await t.pump();
    for (var i = 0; i < 30; i++) {
      if (await t.runAsync(path.exists) == false) break;
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    expect(await t.runAsync(path.exists), isFalse);
    expect(file.sizeChecks, 0);
    expect(file.reads, 0);
    expect(c.takes, 1);
    expect(c.disposals, 1);
    expect(find.byKey(const Key('camera-return')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('capture error after deadline does not restore preview', (
    t,
  ) async {
    final c = DelayedCamera()..initialization.complete();
    await mount(t, () async => [camera], (_) => c);
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump(const Duration(seconds: 15));
    await t.pump();
    c.picture.completeError(StateError('late native failure'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('camera-return')), findsOneWidget);
    expect(find.text('camera-preview'), findsNothing);
    expect(c.disposals, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('late photo after close is not read or returned', (t) async {
    final c = DelayedCamera()..initialization.complete();
    await mount(t, () async => [camera], (_) => c);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    final file = DelayedFile();
    c.picture.complete(file);
    await t.pumpAndSettle();
    expect(file.reads, 0);
    expect(c.disposals, 1);
    expect(t.takeException(), isNull);
  });
  testWidgets('closing while photo bytes are pending rejects late bytes', (
    t,
  ) async {
    final c = DelayedCamera()..initialization.complete();
    final file = DelayedFile();
    c.picture.complete(file);
    await mount(t, () async => [camera], (_) => c);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    expect(file.reads, 1);
    await t.pumpWidget(const SizedBox());
    file.read.complete(Uint8List.fromList([255, 216, 0, 0]));
    await t.pumpAndSettle();
    expect(c.disposals, 1);
    expect(t.takeException(), isNull);
  });
  testWidgets('over-limit photo is deleted without reading its payload', (
    t,
  ) async {
    final root = await t.runAsync(
      () => Directory.systemTemp.createTemp('summon-camera-limit-'),
    );
    final path = File('${root!.path}/oversize.jpg');
    await t.runAsync(() => path.writeAsBytes([255, 216, 1, 2]));
    final file = DelayedFile(size: byteLimit + 1, pathOverride: path.path);
    file.read.complete(Uint8List(byteLimit + 1));
    final c = DelayedCamera()..initialization.complete();
    c.picture.complete(file);
    await mount(t, () async => [camera], (_) => c);
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    for (var i = 0; i < 30; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
      if (await t.runAsync(path.exists) == false) break;
    }
    expect(await t.runAsync(path.exists), isFalse);
    await t.runAsync(() => root.delete(recursive: true));
    await t.pumpAndSettle();
    expect(file.sizeChecks, 1);
    expect(file.reads, 0);
    expect(file.fullReads, 0);
    expect(find.text('拍摄失败或图像超限，请重试。'), findsOneWidget);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('camera-take'))).onPressed,
      isNotNull,
    );
  });

  for (final stalledProbe in [1, 2]) {
    testWidgets('photo metadata deadline at probe $stalledProbe', (t) async {
      final length = Completer<int>();
      final file = DelayedFile()
        ..pendingSize = length.future
        ..stallSizeCheck = stalledProbe;
      file.read.complete(Uint8List.fromList([255, 216, 1, 2]));
      final c = DelayedCamera()..initialization.complete();
      c.picture.complete(file);
      CapturedSense? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<CapturedSense>(
                    MaterialPageRoute(
                      builder: (_) => CameraCapturePage(
                        loadCameras: () async => [camera],
                        createSession: (_) => c,
                      ),
                    ),
                  );
                },
                child: const Text('open camera'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open camera'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('camera-take')));
      await t.pump();
      expect(file.sizeChecks, stalledProbe);
      expect(file.reads, stalledProbe - 1);
      await t.pump(const Duration(milliseconds: 14999));
      expect(find.text('camera-preview'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 1));
      await t.pump();
      expect(find.byKey(const Key('camera-return')), findsOneWidget);
      expect(find.text('camera-preview'), findsNothing);
      expect(c.disposals, 1);
      expect(result, isNull);
      length.complete(4);
      await t.pumpAndSettle();
      expect(file.reads, stalledProbe - 1);
      expect(file.sizeChecks, stalledProbe);
      expect(c.disposals, 1);
      expect(result, isNull);
      await t.tap(find.byKey(const Key('camera-return')));
      await t.pumpAndSettle();
      expect(find.text('open camera'), findsOneWidget);
      expect(result, isNull);
      expect(c.disposals, 1);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a byte stream cannot keep capture open after partial data', (
    t,
  ) async {
    final c = DelayedCamera()..initialization.complete();
    final file = StallingPhotoStream();
    c.picture.complete(file);
    await mount(t, () async => [camera], (_) => c);
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    expect(file.sizeChecks, 1);
    file.stream.add(Uint8List.fromList([255, 216]));
    await t.pump(const Duration(seconds: 10));
    file.stream.add(Uint8List.fromList([1]));
    await t.pump(const Duration(milliseconds: 4999));
    expect(find.text('camera-preview'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1));
    await t.pump();
    final exits = find.byKey(const Key('camera-return')).evaluate().isNotEmpty;
    final cancelsAtDeadline = file.cancels;
    if (file.stream.hasListener) file.stream.add(Uint8List.fromList([2]));
    unawaited(file.stream.close());
    await t.pumpAndSettle();
    expect(exits, isTrue);
    expect(cancelsAtDeadline, 1);
    expect(file.sizeChecks, 1);
    expect(c.disposals, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('backgrounding during the size check never starts payload read', (
    t,
  ) async {
    final length = Completer<int>();
    final file = DelayedFile()..pendingSize = length.future;
    file.read.complete(Uint8List.fromList([255, 216, 1, 2]));
    final c = DelayedCamera()..initialization.complete();
    c.picture.complete(file);
    await mount(t, () async => [camera], (_) => c);
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    length.complete(4);
    await t.pumpAndSettle();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(file.sizeChecks, 1);
    expect(file.reads, 0);
    expect(file.fullReads, 0);
    expect(find.text('相机已关闭'), findsOneWidget);
  });

  for (final (name, reported, later, actual, accepted) in [
    ('exact limit', byteLimit, byteLimit, byteLimit, true),
    ('shrank during read', 5, 4, 4, false),
    ('grew during read', 4, byteLimit + 1, 8, false),
  ]) {
    testWidgets('camera route: $name', (t) async {
      final bytes = Uint8List(actual)..setAll(0, [255, 216, 1, 2]);
      final file = DelayedFile(size: reported, followupSize: later);
      file.read.complete(bytes);
      final c = DelayedCamera()..initialization.complete();
      c.picture.complete(file);
      CapturedSense? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<CapturedSense>(
                    MaterialPageRoute(
                      builder: (_) => CameraCapturePage(
                        loadCameras: () async => [camera],
                        createSession: (_) => c,
                      ),
                    ),
                  );
                },
                child: const Text('open camera'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open camera'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('camera-take')));
      await t.pump();
      // Native temporary-file cleanup crosses the fake-async boundary.
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump();
        if (result != null ||
            find.text('拍摄失败或图像超限，请重试。').evaluate().isNotEmpty) {
          break;
        }
      }
      await t.pumpAndSettle();
      expect(file.requestedStart, 0);
      expect(file.requestedEnd, reported);
      expect(file.fullReads, 0);
      if (accepted) {
        expect(result?.mimeType, 'image/jpeg');
        expect(result?.bytes.length, byteLimit);
        expect(
          result?.bytes.asMap().entries.every((e) => bytes[e.key] == e.value),
          isTrue,
        );
        expect(c.disposals, 1);
      } else {
        expect(result, isNull);
        expect(find.text('拍摄失败或图像超限，请重试。'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('covering route retires camera and never receives a late photo', (
    t,
  ) async {
    final cameraSession = DelayedCamera()..initialization.complete();
    final navigator = GlobalKey<NavigatorState>();
    final directory = await t.runAsync(
      () => Directory.systemTemp.createTemp('summon-camera-covered-'),
    );
    addTearDown(() => directory!.delete(recursive: true));
    final temp = File('${directory!.path}/photo.jpg');
    await t.runAsync(() => temp.writeAsBytes([255, 216, 0, 0]));
    final file = DelayedFile(pathOverride: temp.path)
      ..read.complete(Uint8List.fromList([255, 216, 0, 0]));
    CapturedSense? captured;
    var returned = false;
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: TextButton(
            onPressed: () async {
              captured = await navigator.currentState!.push<CapturedSense>(
                MaterialPageRoute(
                  builder: (_) => CameraCapturePage(
                    loadCameras: () async => [camera],
                    createSession: (_) => cameraSession,
                  ),
                ),
              );
              returned = true;
            },
            child: const Text('camera owner'),
          ),
        ),
      ),
    );
    await t.tap(find.text('camera owner'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('camera-take')));
    await t.pump();
    expect(cameraSession.takes, 1);
    navigator.currentState!.push<Object?>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('another surface')),
      ),
    );
    await t.pumpAndSettle();
    expect(cameraSession.disposals, 1);
    cameraSession.picture.complete(file);
    await t.pump();
    for (var i = 0; i < 30 && temp.existsSync(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(temp.existsSync(), false);
    expect(file.sizeChecks, 0);
    expect(file.reads, 0);
    expect(find.text('another surface'), findsOneWidget);
    expect(returned, false);
    navigator.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.text('相机已关闭'), findsOneWidget);
    expect(find.text('camera-preview'), findsNothing);
    expect(cameraSession.disposals, 1);
    navigator.currentState!.pop();
    await t.pumpAndSettle();
    expect(returned, true);
    expect(captured, isNull);
    expect(find.text('camera owner'), findsOneWidget);
  });

  testWidgets('route pop marks abandoned before exit transition completes', (
    t,
  ) async {
    final enumeration = Completer<List<CameraDescription>>();
    int creates = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CameraCapturePage(
                    loadCameras: () => enumeration.future,
                    createSession: (_) {
                      creates++;
                      return DelayedCamera();
                    },
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.pageBack(); // Route is still mounted during its exit animation.
    enumeration.complete([camera]);
    await t.pump();
    expect(creates, 0);
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });
  testWidgets(
    'late native photo is removed without popping parent route twice',
    (t) async {
      final c = DelayedCamera()..initialization.complete();
      final directory = await t.runAsync(
        () => Directory.systemTemp.createTemp('summon-camera-late-'),
      );
      final file = File('${directory!.path}/photo.jpg');
      await t.runAsync(() => file.writeAsBytes([255, 216, 0, 0]));
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CameraCapturePage(
                      loadCameras: () async => [camera],
                      createSession: (_) => c,
                    ),
                  ),
                ),
                child: const Text('camera-parent'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('camera-parent'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('camera-take')));
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      c.picture.complete(XFile(file.path));
      await t.pump(); // Flush the fake-async capture continuation before real file I/O.
      for (var i = 0; i < 30; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump();
        if (await t.runAsync(file.exists) == false) break;
      }
      expect(await t.runAsync(file.exists), isFalse);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('camera-parent'), findsOneWidget);
      expect(c.disposals, 1);
      expect(t.takeException(), isNull);
      await t.runAsync(() => directory.delete(recursive: true));
    },
  );
}
