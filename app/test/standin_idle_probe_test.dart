import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/main.dart';
import 'package:summon_app/standin_avatar.dart';

import 'creature_home_minimal_test.dart' show pureHome, response;

void main() {
  testWidgets('useful stand-in first pump does not depend on usage response', (
    t,
  ) async {
    final pending = Completer<http.Response>();
    var requests = 0;
    final client = MockClient((request) {
      expect(request.url.path, '/scene/usage');
      requests++;
      return pending.future;
    });
    await t.pumpWidget(SummonApp(client: client));
    pureHome();
    expect(requests, 1);
    expect(pending.isCompleted, false);
    pending.complete(
      response({
        'schema': 'real-usage-history.v1',
        'items': [],
        'learningSaturated': false,
        'minUses': 2,
        'sourceTrust': 'host-actions-and-client-presentation-reports',
      }),
    );
    await t.pump();
    pureHome();
    await t.pumpWidget(const SizedBox());
    client.close();
  });

  testWidgets('foreground changes still update the painter at a static phase', (
    t,
  ) async {
    await t.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: StandInAvatar(speaking: true),
        ),
      ),
    );
    StandInPainter painter() =>
        t.widget<CustomPaint>(find.byKey(const Key('standin-paint'))).painter!
            as StandInPainter;
    expect(painter().phase, 0);
    expect(painter().speaking, true);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(painter().phase, 0);
    expect(painter().speaking, false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(painter().phase, 0);
    expect(painter().speaking, true);
  });

  testWidgets('profile configurations across twelve simulated idle seconds', (
    t,
  ) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final root = GlobalKey();
    final finder = find.byKey(const Key('standin-paint'));
    final frames = <String, String>{};
    await t.pumpWidget(RepaintBoundary(key: root, child: const SummonApp()));
    pureHome();
    await t.pump();
    var old = t.widget<CustomPaint>(finder);
    var configurations = 0, painters = 0;
    Future<void> fingerprint(int us) async {
      final boundary =
          root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          frames['$us'] = sha256
              .convert(bytes!.buffer.asUint8List())
              .toString();
        } finally {
          image.dispose();
        }
      });
    }

    await fingerprint(0);
    var previousUs = 0;
    for (var index = 1; index <= 720; index++) {
      final us = index * 1000000 ~/ 60;
      await t.pump(Duration(microseconds: us - previousUs));
      previousUs = us;
      final next = t.widget<CustomPaint>(finder);
      if (!identical(old, next)) configurations++;
      if (!identical(old.painter, next.painter)) painters++;
      old = next;
      if ([75, 150, 300, 360, 660, 720].contains(index)) {
        await fingerprint(us);
      }
    }
    expect(configurations, 0);
    expect(painters, 0);
    expect(frames.length, 7);
    expect(frames['6000000'], frames['0']);
    expect(frames['12000000'], frames['0']);
    expect(frames.values.toSet().length, greaterThan(3));
    debugPrint(
      'AVATAR_IDLE_PROBE ${jsonEncode({'pumpedFrames': 720, 'simulatedMicroseconds': previousUs, 'customPaintReplacements': configurations, 'painterReplacements': painters, 'rgbaSha256': frames})}',
    );
    await t.pumpWidget(const SizedBox());
  });
}
