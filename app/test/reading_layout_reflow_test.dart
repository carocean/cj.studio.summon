import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/reading_contract.dart';
import 'package:summon_app/reading_surface.dart';

/// A deliberately scoped layout witness, not a page-turn implementation.
/// Logical UTF-16 offsets index the rendered joined text (including gaps).
({int offset, int fullyVisible}) measureFirstClippedCluster(
  RenderParagraph paragraph,
  Rect viewport,
  String joined,
) {
  var offset = 0, fullyVisible = 0;
  for (final grapheme in joined.characters) {
    final end = offset + grapheme.length;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: end),
    );
    // Hard line break or zero-width cluster: no painted box. Keep its source
    // position and do not use it alone as a visually supported page boundary.
    final ink = boxes.where((b) => b.bottom > b.top && b.right > b.left);
    if (ink.isNotEmpty) {
      if (ink.any(
        (b) =>
            paragraph.localToGlobal(b.toRect().bottomLeft).dy >
            viewport.bottom + 0.01,
      )) {
        return (offset: offset, fullyVisible: fullyVisible);
      }
      fullyVisible++;
    }
    offset = end;
  }
  return (offset: joined.length, fullyVisible: fullyVisible);
}

typedef LayoutWitness = ({
  int generation,
  int revision,
  String resourceDigest,
  int firstClippedOffset,
});

/// Only a consumer-side rehearsal: the candidate is derived from the latest
/// measured frame, never handed in as a guessed caller target.
int? candidateFromCurrent(LayoutWitness captured, LayoutWitness current) =>
    captured.generation == current.generation &&
        captured.revision == current.revision &&
        captured.resourceDigest == current.resourceDigest
    ? current.firstClippedOffset
    : null;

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

  test(
    'rendered boundaries keep source scalar units and reject unmapped gaps',
    () {
      final vectors =
          (jsonDecode(
                File('test/fixtures/reading_vectors.json').readAsStringSync(),
              )['vectors']
              as List);
      final resource = vectors[3]['resource'] as Map<String, dynamic>;
      expect(readingRenderedBoundary(resource, -1), isNull);
      expect(readingRenderedBoundary(resource, 0), (
        blockId: 'first',
        scalarOffset: 0,
      ));
      expect(readingRenderedBoundary(resource, 1), (
        blockId: 'first',
        scalarOffset: 1,
      ));
      expect(readingRenderedBoundary(resource, 2), isNull); // Half of 😀.
      expect(readingRenderedBoundary(resource, 3), (
        blockId: 'first',
        scalarOffset: 2,
      ));
      expect(
        readingRenderedBoundary(resource, 4),
        isNull,
      ); // e followed by combining mark.
      expect(readingRenderedBoundary(resource, 6), (
        blockId: 'first',
        scalarOffset: 5,
      ));
      expect(
        readingRenderedBoundary(resource, 7),
        isNull,
      ); // Rendering separator.
      expect(readingRenderedBoundary(resource, 8), (
        blockId: 'second',
        scalarOffset: 0,
      ));
      expect(readingRenderedBoundary(resource, 12), (
        blockId: 'second',
        scalarOffset: 4,
      ));
      expect(readingRenderedBoundary(resource, 13), isNull);
      expect(
        readingRenderedBoundary({...resource, 'contentDigest': 'wrong'}, 1),
        isNull,
      );
    },
  );

  testWidgets(
    'measured clipped span changes after reflow at the same canonical state',
    (t) async {
      final vectors =
          (jsonDecode(
                File('test/fixtures/reading_vectors.json').readAsStringSync(),
              )['vectors']
              as List);
      final fixture = vectors.first as Map<String, dynamic>;
      final resource = fixture['resource'] as Map<String, dynamic>;
      final reading = <String, dynamic>{
        ...fixture['state'] as Map<String, dynamic>,
        'anchor': {'blockId': 'first', 'scalarOffset': 0},
      };
      final joined = (resource['blocks'] as List)
          .map((b) => b['text'])
          .join('\n\n');
      const widget = Key('reading-layout-witness');
      final page = MaterialApp(
        home: ReadingSurface(
          key: widget,
          resource: resource,
          readingState: reading,
          fontCapabilities: fixture['capabilities'] as Map<String, dynamic>,
        ),
      );
      final finder = find.byKey(const Key('reading-text'));
      final viewportFinder = find.byKey(const Key('reading-viewport'));
      final widths = <double>[260, 520, 260];
      final witnesses = <LayoutWitness>[];
      final boundaries = <int>{0};
      var end = 0;
      for (final cluster in joined.characters) {
        end += cluster.length;
        boundaries.add(end);
      }
      addTearDown(() => t.binding.setSurfaceSize(null));
      for (var frame = 0; frame < widths.length; frame++) {
        await t.binding.setSurfaceSize(Size(widths[frame], 340));
        await t.pumpWidget(page);
        await t.pumpAndSettle();
        final paragraph = t.renderObject<RenderParagraph>(finder);
        final viewport = t.getRect(viewportFinder);
        final state = t.widget<ReadingSurface>(find.byKey(widget)).readingState;
        expect(state['revision'], reading['revision']);
        expect(state['anchor'], {'blockId': 'first', 'scalarOffset': 0});
        expect(t.widget<RichText>(finder).text.toPlainText(), joined);
        final measured = measureFirstClippedCluster(
          paragraph,
          viewport,
          joined,
        );
        expect(measured.offset, inInclusiveRange(1, joined.length - 1));
        expect(boundaries, contains(measured.offset));
        final anchor = readingRenderedBoundary(resource, measured.offset);
        expect(anchor, isNotNull);
        var roundTrip = 0;
        for (final block in resource['blocks'] as List) {
          if (block['id'] == anchor!.blockId) {
            roundTrip += readingScalarToUtf16(
              block['text'],
              anchor.scalarOffset,
            );
            break;
          }
          roundTrip += (block['text'] as String).length + 2;
        }
        expect(roundTrip, measured.offset);

        expect(measured.fullyVisible, greaterThan(0));
        witnesses.add((
          generation: frame + 1,
          revision: state['revision'] as int,
          resourceDigest: resource['contentDigest'] as String,
          firstClippedOffset: measured.offset,
        ));
      }
      final narrow = witnesses[0],
          wide = witnesses[1],
          narrowAgain = witnesses[2];
      expect(wide.firstClippedOffset, isNot(narrow.firstClippedOffset));
      expect(narrowAgain.firstClippedOffset, narrow.firstClippedOffset);
      expect(candidateFromCurrent(narrow, wide), isNull);
      expect(candidateFromCurrent(narrow, narrowAgain), isNull);
      expect(candidateFromCurrent(wide, wide), wide.firstClippedOffset);
      // ignore: avoid_print
      print(
        'reading-render witness narrow/wide/narrow UTF16 offsets: '
        '${narrow.firstClippedOffset}/${wide.firstClippedOffset}/${narrowAgain.firstClippedOffset}',
      );
    },
  );
}
