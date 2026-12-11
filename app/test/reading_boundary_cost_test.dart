import 'dart:convert';
import 'dart:io';
import 'dart:ui' show BoxHeightStyle;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/creature_home.dart';
import 'package:summon_app/interaction_contract.dart';
import 'package:summon_app/main.dart';
import 'package:summon_app/reading_contract.dart';
import 'package:summon_app/reading_surface.dart';

typedef Boundary = ({String blockId, int scalarOffset});

/// Independent, linear reference built from actual glyph geometry. Keeping it
/// in the test also gives a deterministic upper bound on repeated box requests
/// for candidates, without adding a measurement or logging hook to the app.
({Boundary? target, int calls}) reference(
  RenderParagraph paragraph,
  Rect viewport,
  Map<String, dynamic> resource,
) {
  var offset = 0, calls = 0;
  var sawFullLine = false;
  for (final cluster in paragraph.text.toPlainText().characters) {
    final end = offset + cluster.length;
    ++calls;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: end),
      boxHeightStyle: BoxHeightStyle.max,
    );
    final aboveViewport = viewport.top + 0.01;
    var visible = false, fullyInside = true, clippedBelow = false;
    for (final box in boxes) {
      if (box.left >= box.right || box.top >= box.bottom) continue;
      final lower = paragraph.localToGlobal(box.toRect().bottomLeft).dy;
      if (lower <= aboveViewport) continue;
      if (box.direction != TextDirection.ltr) {
        return (target: null, calls: calls);
      }
      visible = true;
      clippedBelow |= lower > viewport.bottom + 0.01;
      final upper = paragraph.localToGlobal(box.toRect().topLeft).dy;
      fullyInside &= upper >= viewport.top - 0.01;
    }
    if (clippedBelow) {
      return (
        target: sawFullLine ? readingRenderedBoundary(resource, offset) : null,
        calls: calls,
      );
    }
    if (visible && fullyInside) sawFullLine = true;
    offset = end;
  }
  return (target: null, calls: calls);
}

Map<String, dynamic> longResource(Map<String, dynamic> template, String unit) {
  final repeat = 1900 ~/ unit.runes.length;
  final text = List<String>.filled(repeat, unit).join();
  final blocks = List.generate(
    4,
    (i) => {'id': 'section-${i + 1}', 'text': text},
  );
  final payload = {'resourceId': template['resourceId'], 'blocks': blocks};
  return {
    ...template,
    ...payload,
    'contentDigest':
        'sha256:${sha256.convert(utf8.encode('cj.summon.c1\u0000reading-content\u0000${interactionCanonical(payload)}'))}',
  };
}

Future<void> frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  await t.pump();
}

void main() {
  setUpAll(() async {
    final font = FontLoader('SummonPreviewSC')
      ..addFont(
        File('assets/fonts/NotoSansCJKsc-Regular.extracted.otf')
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    await font.load();
  });

  final cohorts = {
    'cjk-first': '山海之间，旧事未远。 River eight, e\u0301 and 🙂. 转角。\n',
    'mixed-direction': 'Beginning. אבג. 山海。 End of line.\n',
    'latin-first': 'Late wind and stone, e\u0301 at noon. 山月照长河，回望。\n',
  };
  for (final fixture in cohorts.entries) {
    testWidgets('long reader boundary cost: ${fixture.key}', (t) async {
      final mixed = fixture.key == 'mixed-direction';
      final vector =
          (jsonDecode(
                        File('test/fixtures/reading_vectors.json')
                            .readAsStringSync(),
                      )['vectors']
                      as List)
                  .first
              as Map<String, dynamic>;
      final resource = longResource(vector['resource'], fixture.value);
      final blocks = resource['blocks'] as List;
      final scalars = blocks.fold<int>(
        0,
        (n, b) => n + (b['text'] as String).runes.length,
      );
      expect(scalars, inInclusiveRange(7350, 8000));
      expect(validatedReadingResource(resource), isNotNull);
      final state = {
        ...vector['state'] as Map<String, dynamic>,
        'contentDigest': resource['contentDigest'],
        'anchor': {'blockId': 'section-1', 'scalarOffset': 0},
      };
      final home = CreatureHomeController();
      final access = ValueNotifier(true);
      final probe = ReadingViewportProbe();
      final client = MockClient((_) async => http.Response('{}', 200));
      await t.binding.setSurfaceSize(const Size(360, 470));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        SummonApp(controller: home, client: client, localReadingAccess: access),
      );
      await frames(t);
      expect(
        await home.presentLocalReading(
          resource: resource,
          state: state,
          fonts: vector['capabilities'],
          coverTitle: '本地布局',
          viewportProbe: probe,
        ),
        CreaturePresentationResult.shown,
      );
      await frames(t);
      await t.tap(find.byKey(const Key('reading-open-cover')));
      await frames(t);
      final viewport = find.byKey(const Key('reading-viewport'));
      final para = find.byKey(const Key('reading-text'));
      final position = t
          .state<ScrollableState>(
            find.descendant(of: viewport, matching: find.byType(Scrollable)),
          )
          .position;
      final offsets = <ReadingViewportObservation>[];
      final calls = <int>[];
      for (final fraction in [0.0, 0.50, 0.90]) {
        position.jumpTo(fraction * position.maxScrollExtent);
        await frames(t);
        final obs = probe.observe()!;
        final measured = reference(
          t.renderObject<RenderParagraph>(para),
          t.getRect(viewport),
          resource,
        );
        expect(measured.target, mixed ? isNull : isNotNull);
        for (final old in offsets) {
          expect(probe.nextBoundary(old), isNull);
        }
        offsets.add(obs);
        calls.add(measured.calls);
        expect(probe.nextBoundary(obs), measured.target);
        final timings = <int>[];
        for (var i = 0; i < 3; i++) {
          expect(probe.nextBoundary(obs), measured.target);
        }
        for (var i = 0; i < 15; i++) {
          final clock = Stopwatch()..start();
          final actual = probe.nextBoundary(obs);
          clock.stop();
          expect(actual, measured.target);
          timings.add(clock.elapsedMicroseconds);
        }
        timings.sort();
        debugPrintSynchronously(
          'reading-boundary ${fixture.key} scalars=$scalars ratio=$fraction '
          'reference-box-queries=${measured.calls} anchor=${measured.target} '
          'production-probe-us p50=${timings[7]} p95=${timings[14]}',
        );
      }
      expect(calls[1], greaterThan(calls[0] * 4));
      expect(calls[2], greaterThan(calls[1]));
      await t.binding.setSurfaceSize(const Size(456, 470));
      await frames(t);
      position.jumpTo(position.maxScrollExtent * 0.84);
      await frames(t);
      final reflow = probe.observe()!;
      expect(reflow.revision, offsets.last.revision);
      expect(probe.nextBoundary(offsets.last), isNull);
      final wide = reference(
        t.renderObject<RenderParagraph>(para),
        t.getRect(viewport),
        resource,
      );
      expect(probe.nextBoundary(reflow), wide.target);
      position.jumpTo(position.maxScrollExtent);
      await frames(t);
      expect(probe.nextBoundary(probe.observe()!), isNull);
      access.value = false;
      await frames(t);
      expect(probe.observe(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      client.close();
      access.dispose();
    });
  }
}
