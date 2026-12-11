import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/creature_home.dart';
import 'package:summon_app/main.dart';
import 'package:summon_app/reading_contract.dart';
import 'package:summon_app/reading_surface.dart';
import 'package:summon_app/standin_avatar.dart';

const cover = Key('reading-cover');
const open = Key('reading-open-cover');
const text = Key('reading-text');

Map<String, dynamic> fixture() =>
    (jsonDecode(
                  File('test/fixtures/reading_vectors.json').readAsStringSync(),
                )['vectors']
                as List)
            .first
        as Map<String, dynamic>;

Future<void> frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
  await t.pump();
}

Future<CreaturePresentationResult> present(
  CreatureHomeController home,
  Map<String, dynamic> v,
) => home.presentLocalReading(
  resource: v['resource'],
  state: v['state'],
  fonts: v['capabilities'],
  coverTitle: '本地测试选段',
);

Map<String, dynamic> appearanceSnapshot(
  Map<String, dynamic> fixture,
  int revision, {
  bool move = false,
}) => {
  ...(fixture['state'] as Map<String, dynamic>),
  'revision': revision,
  if (move) 'anchor': {'blockId': 'first', 'scalarOffset': 0},
  'presentation': {
    ...(fixture['state']['presentation'] as Map<String, dynamic>),
    'background': '#ffc0cb',
    'textScalePermille': 1250,
  },
};

void main() {
  testWidgets('background edit keeps manual reading position without saving', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final appearance = LocalReadingAppearanceHandle();
    final probe = ReadingViewportProbe();
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response('{}', 200);
    });
    await t.binding.setSurfaceSize(const Size(500, 440));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    final v = fixture();
    final state = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    final initialRequests = requests.length;
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: state,
        fonts: v['capabilities'],
        appearance: appearance,
        viewportProbe: probe,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    final started = probe.observe()!;
    final viewport = find.byKey(const Key('reading-viewport'));
    final scrollable = find.descendant(
      of: viewport,
      matching: find.byType(Scrollable),
    );
    final position = t.state<ScrollableState>(scrollable).position;
    position.jumpTo(started.scrollOffset + 120);
    await frames(t);
    final before = probe.observe()!;
    expect(before.scrollOffset, greaterThan(started.scrollOffset + 50));
    expect(
      appearance.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: before.revision,
          background: '#ffeedd',
        ),
      ),
      true,
    );
    await frames(t);
    final recolored = probe.observe()!;
    expect(recolored.revision, before.revision + 1);
    expect(probe.isCurrent(before), false);
    expect(recolored.scrollOffset, before.scrollOffset);
    final backgrounds = t.widgetList<ColoredBox>(
      find.ancestor(of: viewport, matching: find.byType(ColoredBox)),
    );
    expect(backgrounds.any((b) => b.color == const Color(0xffffeedd)), true);
    expect(
      appearance.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: recolored.revision,
          background: '#ddeeff',
          textScalePermille: 1500,
        ),
      ),
      true,
    );
    await frames(t);
    expect(probe.observe()!.scrollOffset, started.scrollOffset);
    expect(requests.length, initialRequests);
    expect(state['anchor'], {'blockId': 'first', 'scalarOffset': 0});
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets(
    'trusted appearance refresh keeps open text and exact anchor visible',
    (t) async {
      final home = CreatureHomeController(), access = ValueNotifier(true);
      final handle = LocalReadingAppearanceHandle();
      final client = MockClient((_) async => http.Response('{}', 200));
      await t.pumpWidget(
        SummonApp(controller: home, client: client, localReadingAccess: access),
      );
      await frames(t);
      final v = fixture();
      Future<CreaturePresentationResult> openWith(
        LocalReadingAppearanceHandle a,
      ) => home.presentLocalReading(
        resource: v['resource'],
        state: v['state'],
        fonts: v['capabilities'],
        coverTitle: '本地测试选段',
        appearance: a,
      );
      final revision = v['state']['revision'] as int;
      expect(handle.apply(appearanceSnapshot(v, revision + 1)), false);
      expect(await openWith(handle), CreaturePresentationResult.shown);
      await frames(t);
      await t.tap(find.byKey(open));
      await frames(t);
      final before = t.widget<RichText>(find.byKey(text)).text.toPlainText();
      expect(handle.apply(appearanceSnapshot(v, revision + 2)), false);
      expect(
        handle.apply(appearanceSnapshot(v, revision + 1, move: true)),
        false,
      );
      final style = appearanceSnapshot(v, revision + 1);
      expect(handle.apply(style), true);
      expect(handle.apply(style), false);
      style['presentation']['textScalePermille'] = 2000;
      await frames(t);
      expect(find.byKey(cover), findsNothing);
      final widget = t.widget<RichText>(find.byKey(text));
      expect(widget.text.toPlainText(), before);
      expect(widget.text.style!.fontSize, 22.5);
      final viewport = find.byKey(const Key('reading-viewport'));
      final background = find.ancestor(
        of: viewport,
        matching: find.byType(ColoredBox),
      );
      expect(
        t
            .widgetList<ColoredBox>(background)
            .any((b) => b.color == const Color(0xffffc0cb)),
        isTrue,
      );
      final blocks = v['resource']['blocks'] as List;
      final String first = blocks.first['text'], second = blocks[1]['text'];
      final offset =
          first.length +
          2 +
          readingCaretUtf16(second, v['state']['anchor']['scalarOffset']);
      final paragraph = t.renderObject<RenderParagraph>(find.byKey(text));
      final caret = paragraph.localToGlobal(
        paragraph.getOffsetForCaret(TextPosition(offset: offset), Rect.zero),
      );
      expect(
        caret.dy,
        inInclusiveRange(
          t.getTopLeft(viewport).dy - 1,
          t.getBottomLeft(viewport).dy,
        ),
      );
      access.value = false;
      expect(handle.apply(appearanceSnapshot(v, revision + 2)), false);
      access.value = true;
      await frames(t);
      expect(await openWith(handle), CreaturePresentationResult.blocked);
      expect(
        await openWith(LocalReadingAppearanceHandle()),
        CreaturePresentationResult.shown,
      );
      await frames(t);
      expect(handle.apply(appearanceSnapshot(v, revision + 2)), false);
      expect(find.byKey(cover), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      access.dispose();
    },
  );

  testWidgets('typed local appearance edit is atomic and revision-bound', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final handle = LocalReadingAppearanceHandle();
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.method);
      return http.Response('{}', 200);
    });
    final v = fixture();
    final revision = v['state']['revision'] as int;
    final paint = LocalReadingAppearanceEdit(
      expectedRevision: revision,
      background: '#ddeeff',
      textScalePermille: 1500,
    );
    expect(handle.edit(paint), false);
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    final initialRequests = requests.length;
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: v['state'],
        fonts: v['capabilities'],
        coverTitle: '本地测试选段',
        appearance: handle,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    await t.tap(find.byKey(open));
    await frames(t);
    String reading() => t.widget<RichText>(find.byKey(text)).text.toPlainText();
    final original = reading();
    expect(
      handle.edit(LocalReadingAppearanceEdit(expectedRevision: revision)),
      false,
    );
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision,
          background: 'not-a-colour',
          textScalePermille: 1500,
        ),
      ),
      false,
    );
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision,
          background: '#ddeeff',
          fontRef: 'UninstalledFont',
        ),
      ),
      false,
    );
    await frames(t);
    expect(t.widget<RichText>(find.byKey(text)).text.style!.fontSize, 18);
    expect(handle.edit(paint), true);
    expect(handle.edit(paint), false);
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision,
          background: '#eeeeee',
        ),
      ),
      false,
    );
    expect(handle.apply(appearanceSnapshot(v, revision + 1)), false);
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision + 1,
          background: '#ddeeff',
        ),
      ),
      false,
    );
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision + 1,
          textScalePermille: 2001,
        ),
      ),
      false,
    );
    await frames(t);
    expect(reading(), original);
    expect(t.widget<RichText>(find.byKey(text)).text.style!.fontSize, 27);
    expect(find.byKey(cover), findsNothing);
    final boxes = t.widgetList<ColoredBox>(
      find.ancestor(
        of: find.byKey(const Key('reading-viewport')),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(boxes.any((box) => box.color == const Color(0xffddeeff)), true);
    final followup = LocalReadingAppearanceEdit(
      expectedRevision: revision + 1,
      textScalePermille: 1000,
    );
    expect(handle.edit(followup), true);
    await t.pageBack();
    await frames(t);
    expect(
      handle.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: revision + 2,
          background: '#ffffff',
        ),
      ),
      false,
    );
    expect(find.byType(StandInAvatar), findsOneWidget);
    expect(requests, hasLength(initialRequests));
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets(
    'explicit local go-to preserves source and scrolls to its scalar anchor',
    (t) async {
      final home = CreatureHomeController(), access = ValueNotifier(true);
      final navigation = LocalReadingNavigationHandle();
      final appearance = LocalReadingAppearanceHandle();
      final requests = <String>[];
      final client = MockClient((r) async {
        requests.add(r.method);
        return http.Response('{}', 200);
      });
      final v = fixture(), revision = fixture()['state']['revision'] as int;
      final resource = v['resource'];
      final first = resource['blocks'][0]['text'] as String;
      LocalReadingGoTo to(
        int expected,
        String block,
        int offset, {
        String? digest,
      }) => LocalReadingGoTo(
        expectedRevision: expected,
        resourceId: resource['resourceId'],
        contentDigest: digest ?? (resource['contentDigest'] as String),
        blockId: block,
        scalarOffset: offset,
      );
      expect(navigation.goTo(to(revision, 'first', 4)), false);
      await t.pumpWidget(
        SummonApp(controller: home, client: client, localReadingAccess: access),
      );
      await frames(t);
      final beforeRequests = requests.length;
      Future<CreaturePresentationResult> show(
        LocalReadingNavigationHandle h, {
        LocalReadingAppearanceHandle? a,
      }) => home.presentLocalReading(
        resource: v['resource'],
        state: v['state'],
        fonts: v['capabilities'],
        coverTitle: '阅读定位测试',
        navigation: h,
        appearance: a,
      );
      expect(
        await show(navigation, a: appearance),
        CreaturePresentationResult.shown,
      );
      await frames(t);
      await t.tap(find.byKey(open));
      await frames(t);
      ReadingSurface surface() =>
          t.widget<ReadingSurface>(find.byType(ReadingSurface));
      String textValue() =>
          t.widget<RichText>(find.byKey(text)).text.toPlainText();
      final originalText = textValue();
      final originalStyle = surface().readingState['presentation'];
      expect(
        navigation.goTo(to(revision, 'first', 4, digest: 'not-this-source')),
        false,
      );
      expect(navigation.goTo(to(revision, 'missing', 0)), false);
      expect(
        navigation.goTo(to(revision, 'first', first.runes.length + 1)),
        false,
      );
      final target = to(revision, 'first', 4);
      expect(navigation.goTo(target), true);
      expect(navigation.goTo(target), false);
      expect(navigation.goTo(to(revision + 1, 'first', 4)), false);
      expect(navigation.goTo(to(revision, 'second', 3)), false);
      expect(
        appearance.edit(
          LocalReadingAppearanceEdit(
            expectedRevision: revision,
            background: '#ddeeff',
          ),
        ),
        false,
      );
      await frames(t);
      expect(surface().readingState['anchor'], {
        'blockId': 'first',
        'scalarOffset': 4,
      });
      expect(surface().readingState['presentation'], originalStyle);
      expect(textValue(), originalText);
      expect(find.byKey(cover), findsNothing);
      final paragraph = t.renderObject<RenderParagraph>(find.byKey(text));
      final viewport = find.byKey(const Key('reading-viewport'));
      void expectVisible(int utf16) {
        final caret = paragraph.localToGlobal(
          paragraph.getOffsetForCaret(TextPosition(offset: utf16), Rect.zero),
        );
        expect(
          caret.dy,
          inInclusiveRange(
            t.getTopLeft(viewport).dy - 1,
            t.getBottomLeft(viewport).dy,
          ),
        );
      }

      expectVisible(readingCaretUtf16(first, 4));
      expect(
        navigation.goTo(to(revision + 1, 'first', first.runes.length)),
        true,
      );
      await frames(t);
      expect(
        surface().readingState['anchor']['scalarOffset'],
        first.runes.length,
      );
      expectVisible(first.length);
      expect(textValue(), originalText);
      access.value = false;
      expect(navigation.goTo(to(revision + 2, 'second', 3)), false);
      await frames(t);
      access.value = true;
      expect(await show(navigation), CreaturePresentationResult.blocked);
      expect(
        await show(LocalReadingNavigationHandle()),
        CreaturePresentationResult.shown,
      );
      await frames(t);
      expect(navigation.goTo(to(revision + 2, 'second', 3)), false);
      expect(find.byKey(cover), findsOneWidget);
      expect(requests, hasLength(beforeRequests));
      await t.pumpWidget(const SizedBox.shrink());
      access.dispose();
    },
  );

  testWidgets('actual reader probe retires layout and scroll observations', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe();
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.method);
      return http.Response('{}', 200);
    });
    final v = fixture();
    final s = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    final appearance = LocalReadingAppearanceHandle();
    const initial = Size(500, 440);
    await t.binding.setSurfaceSize(initial);
    addTearDown(() => t.binding.setSurfaceSize(null));
    expect(probe.observe(), isNull);
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    final priorRequests = requests.length;
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: s,
        fonts: v['capabilities'],
        coverTitle: '可见阅读状态',
        appearance: appearance,
        viewportProbe: probe,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    expect(probe.observe(), isNull);
    await t.tap(find.byKey(open));
    await frames(t);
    final first = probe.observe()!;
    expect(first.resourceId, v['resource']['resourceId']);
    expect(first.contentDigest, v['resource']['contentDigest']);
    expect(first.revision, s['revision']);
    expect(first.viewport.width, initial.width);
    expect(probe.observe(), same(first));
    final firstBoundary = probe.nextBoundary(first);
    expect(firstBoundary, isNotNull);
    expect(probe.observe(), same(first));
    expect(find.byKey(cover), findsNothing);
    await t.binding.setSurfaceSize(const Size(290, 440));
    await frames(t);
    final reflow = probe.observe()!;
    expect(reflow.revision, first.revision);
    expect(reflow.viewport.width, 290);
    expect(probe.isCurrent(first), false);
    expect(probe.nextBoundary(first), isNull);
    final reflowBoundary = probe.nextBoundary(reflow);
    expect(reflowBoundary, isNotNull);
    expect(reflowBoundary, isNot(firstBoundary));
    await t.binding.setSurfaceSize(initial);
    await frames(t);
    final returned = probe.observe()!;
    expect(returned.viewport, first.viewport);
    expect(returned.scrollOffset, first.scrollOffset);
    expect(probe.nextBoundary(returned), firstBoundary);
    expect(probe.nextBoundary(first), isNull);
    expect(probe.isCurrent(first), false);
    final scrollable = find.descendant(
      of: find.byKey(const Key('reading-viewport')),
      matching: find.byType(Scrollable),
    );
    final position = t.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(120));
    position.jumpTo(returned.scrollOffset + 100);
    await frames(t);
    expect(probe.observe()!.scrollOffset, returned.scrollOffset + 100);
    expect(probe.isCurrent(returned), false);
    position.jumpTo(returned.scrollOffset);
    await frames(t);
    position.jumpTo(position.maxScrollExtent);
    await frames(t);
    final terminal = probe.observe()!;
    expect(terminal.scrollOffset, position.maxScrollExtent);
    expect(probe.nextBoundary(terminal), isNull);
    position.jumpTo(returned.scrollOffset);
    await frames(t);
    final scrollBack = probe.observe()!;
    expect(scrollBack.scrollOffset, returned.scrollOffset);
    expect(probe.isCurrent(returned), false);
    expect(
      appearance.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: s['revision'],
          textScalePermille: 1400,
        ),
      ),
      true,
    );
    await frames(t);
    final resizedText = probe.observe()!;
    expect(resizedText.revision, first.revision + 1);
    expect(probe.isCurrent(scrollBack), false);
    access.value = false;
    expect(probe.observe(), isNull);
    expect(probe.nextBoundary(resizedText), isNull);
    await frames(t);
    access.value = true;
    await frames(t);
    expect(probe.observe(), isNull);
    expect(requests, hasLength(priorRequests));
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('actual reader explicitly advances once from fresh viewport', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe();
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.method);
      return http.Response('{}', 200);
    });
    final v = fixture();
    final s = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    final appearance = LocalReadingAppearanceHandle();
    final continuation = ReadingContinuationHandle();
    const initial = Size(500, 440);
    await t.binding.setSurfaceSize(initial);
    addTearDown(() => t.binding.setSurfaceSize(null));
    expect(probe.observe(), isNull);
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    final priorRequests = requests.length;
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: s,
        fonts: v['capabilities'],
        coverTitle: '可见阅读状态',
        appearance: appearance,
        viewportProbe: probe,
        continuation: continuation,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    expect(probe.observe(), isNull);
    await t.tap(find.byKey(open));
    await frames(t);
    final first = probe.observe()!;
    expect(first.resourceId, v['resource']['resourceId']);
    expect(first.contentDigest, v['resource']['contentDigest']);
    expect(first.revision, s['revision']);
    expect(first.viewport.width, initial.width);
    expect(probe.observe(), same(first));
    final firstBoundary = probe.nextBoundary(first);
    expect(firstBoundary, isNotNull);
    expect(probe.observe(), same(first));
    expect(find.byKey(cover), findsNothing);

    final scrollable = find.descendant(
      of: find.byKey(const Key('reading-viewport')),
      matching: find.byType(Scrollable),
    );
    final position = t.state<ScrollableState>(scrollable).position;
    position.jumpTo(first.scrollOffset + 100);
    await frames(t);
    expect(continuation.advance(first), false);
    final current = probe.observe()!;
    final successor = probe.nextBoundary(current)!;
    final oldAnch = Map.of(s['anchor'] as Map);
    expect(continuation.advance(current), true);
    expect(continuation.advance(current), false);
    expect(probe.observe(), isNull);
    expect(continuation.advance(first), false);
    await frames(t);
    final next = probe.observe()!;
    expect(next.revision, current.revision + 1);
    expect(next.scrollOffset, greaterThan(current.scrollOffset));
    final view = t.widget<ReadingSurface>(find.byType(ReadingSurface));
    expect(view.alignAnchorAtTop, true);
    expect(view.readingState['anchor'], {
      'blockId': successor.blockId,
      'scalarOffset': successor.scalarOffset,
    });
    expect(s['anchor'], oldAnch);
    expect(view.readingState['presentation'], s['presentation']);
    expect(view.resource, v['resource']);
    final paragraph = t.renderObject<RenderParagraph>(find.byKey(text));
    var offset = 0;
    for (final block in v['resource']['blocks'] as List) {
      final content = block['text'] as String;
      if (block['id'] == successor.blockId) {
        offset += readingCaretUtf16(content, successor.scalarOffset);
        break;
      }
      offset += content.length + readingBlockSeparator.length;
    }
    final caret = paragraph.localToGlobal(
      paragraph.getOffsetForCaret(TextPosition(offset: offset), Rect.zero),
    );
    final viewportTop = t
        .getTopLeft(find.byKey(const Key('reading-viewport')))
        .dy;
    expect(next.scrollOffset, lessThan(position.maxScrollExtent));
    expect(caret.dy, closeTo(viewportTop, 0.5));

    expect(
      appearance.edit(
        LocalReadingAppearanceEdit(
          expectedRevision: next.revision,
          background: '#000000',
        ),
      ),
      true,
    );
    // Style already consumed the revision, even before the next frame.
    expect(continuation.advance(next), false);
    await frames(t);
    expect(probe.observe()!.scrollOffset, next.scrollOffset);
    position.jumpTo(position.maxScrollExtent);
    await frames(t);
    final terminal = probe.observe()!;
    expect(continuation.advance(terminal), false);
    expect(probe.observe(), same(terminal));
    position.jumpTo(0);
    await frames(t);
    final beforeRevocation = probe.observe()!;
    expect(probe.nextBoundary(beforeRevocation), isNotNull);
    access.value = false;
    expect(continuation.advance(beforeRevocation), false);
    await frames(t);
    access.value = true;
    await frames(t);
    expect(continuation.advance(beforeRevocation), false);
    expect(requests, hasLength(priorRequests));
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('one explicit request enables repeated real continuation taps', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe(), handle = ReadingContinuationHandle();
    final unrelated = ReadingContinuationHandle();
    final client = MockClient((_) async => http.Response('{}', 200));
    final v = fixture();
    final s = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    final button = find.widgetWithText(FilledButton, '继续阅读');
    await t.binding.setSurfaceSize(const Size(320, 390));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    expect(button, findsNothing);
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: s,
        fonts: v['capabilities'],
        coverTitle: '续读测试',
        viewportProbe: probe,
        continuation: handle,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    expect(button, findsNothing);
    await t.tap(find.byKey(open));
    await frames(t);
    final before = probe.observe()!;
    expect(button, findsNothing);
    expect(unrelated.showControl(before), false);
    expect(handle.showControl(before), true);
    expect(handle.showControl(before), false);
    await frames(t);
    expect(probe.observe(), same(before));
    final oldAction = t.widget<FilledButton>(button).onPressed!;
    await t.tap(button);
    oldAction(); // Immediate replay does not count a second activation.
    await frames(t);
    final afterOne = probe.observe()!;
    expect(afterOne.revision, before.revision + 1);
    expect(afterOne.scrollOffset, greaterThan(before.scrollOffset));
    oldAction(); // An old semantic/click callback cannot use the fresh render.
    await frames(t);
    expect(probe.observe(), same(afterOne));
    expect(t.widget<FilledButton>(button).onPressed, isNotNull);

    final pending = await t.startGesture(t.getCenter(button));
    final beforeResizeAction = t.widget<FilledButton>(button).onPressed!;
    await t.binding.setSurfaceSize(const Size(390, 390));
    await frames(t);
    final afterReflow = probe.observe()!;
    expect(afterReflow.revision, afterOne.revision);
    expect(afterReflow.viewport.width, 390);
    beforeResizeAction();
    await pending.up();
    await frames(t);
    expect(probe.observe(), same(afterReflow));

    await t.tap(button); // A new deliberate tap, with no new host request.
    await frames(t);
    final afterTwo = probe.observe()!;
    expect(afterTwo.revision, before.revision + 2);
    expect(afterTwo.scrollOffset, greaterThan(afterReflow.scrollOffset));
    expect(handle.hideControl(), true);
    expect(handle.hideControl(), false);
    await frames(t);
    expect(button, findsNothing);
    expect(handle.showControl(afterOne), false);
    expect(handle.showControl(afterTwo), true);
    await frames(t);
    final withdrawnAction = t.widget<FilledButton>(button).onPressed!;
    expect(handle.hideControl(), true);
    expect(handle.showControl(afterTwo), true);
    withdrawnAction();
    await frames(t);
    expect(probe.observe(), same(afterTwo));
    final position = t
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const Key('reading-viewport')),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    position.jumpTo(position.maxScrollExtent);
    await frames(t);
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    position.jumpTo(0);
    await frames(t);
    expect(t.widget<FilledButton>(button).onPressed, isNotNull);
    final beforeRevoke = t.widget<FilledButton>(button).onPressed!;
    access.value = false;
    beforeRevoke();
    await frames(t);
    expect(handle.showControl(afterTwo), false);
    expect(button, findsNothing);
    expect(probe.observe(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('resolved continuation intents remain distinct and local', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe(), handle = ReadingContinuationHandle();
    final client = MockClient((_) async => http.Response('{}', 200));
    final v = fixture();
    final s = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    final button = find.widgetWithText(FilledButton, '继续阅读');
    final show = ReadingContinuationIntent.showManualControl;
    final hide = ReadingContinuationIntent.hideManualControl;
    final once = ReadingContinuationIntent.advanceOnce;
    await t.binding.setSurfaceSize(const Size(320, 390));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    Future<void> openReader(
      ReadingViewportProbe probe,
      ReadingContinuationHandle handle,
    ) async {
      expect(
        await home.presentLocalReading(
          resource: v['resource'],
          state: s,
          fonts: v['capabilities'],
          coverTitle: '续读测试',
          viewportProbe: probe,
          continuation: handle,
        ),
        CreaturePresentationResult.shown,
      );
      await frames(t);
      expect(button, findsNothing);
      await t.tap(find.byKey(open));
      await frames(t);
    }

    await frames(t);
    expect(button, findsNothing);
    await openReader(probe, handle);
    final before = probe.observe()!;
    final denied = handle.prepare(show, before)!;
    expect(handle.cancel(denied), true);
    expect(handle.apply(denied), false);
    final superseded = handle.prepare(show, before)!;
    final advance = handle.prepare(once, before)!;
    expect(handle.apply(superseded), false);
    expect(ReadingContinuationHandle().apply(advance), false);
    expect(handle.apply(advance), true);
    expect(handle.apply(advance), false);
    await frames(t);
    final after = probe.observe()!;
    expect(after.revision, before.revision + 1);
    expect(button, findsNothing);

    final present = handle.prepare(show, after)!;
    expect(handle.apply(present), true);
    await frames(t);
    expect(probe.observe(), same(after));
    expect(button, findsOne);
    final staleHide = handle.prepare(hide, after)!;
    await t.binding.setSurfaceSize(const Size(350, 390));
    await frames(t);
    final reflow = probe.observe()!;
    expect(reflow.revision, after.revision);
    expect(handle.apply(staleHide), false);
    await frames(t);
    expect(button, findsOne);
    expect(handle.apply(handle.prepare(hide, reflow)!), true);
    await frames(t);
    expect(button, findsNothing);

    final departed = handle.prepare(show, reflow)!;
    access.value = false;
    expect(handle.apply(departed), false);
    await frames(t);
    access.value = true;
    await frames(t);
    final reopened = ReadingContinuationHandle(),
        freshProbe = ReadingViewportProbe();
    await openReader(freshProbe, reopened);
    expect(reopened.apply(departed), false);
    expect(reopened.prepare(show, reflow), isNull);
    expect(button, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('explicit continuation rearms only after manual scroll settles', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe(), handle = ReadingContinuationHandle();
    final client = MockClient((_) async => http.Response('{}', 200));
    final v = fixture();
    final state = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    await t.binding.setSurfaceSize(const Size(320, 390));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: state,
        fonts: v['capabilities'],
        viewportProbe: probe,
        continuation: handle,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    final before = probe.observe()!;
    final button = find.widgetWithText(FilledButton, '继续阅读');
    expect(button, findsNothing);
    expect(handle.showControl(before), true);
    await frames(t);
    final stale = t.widget<FilledButton>(button).onPressed!;
    final viewport = find.byKey(const Key('reading-viewport'));
    final scrollable = find.descendant(
      of: viewport,
      matching: find.byType(Scrollable),
    );
    final position = t.state<ScrollableState>(scrollable).position;
    // Start a real ScrollPosition drag activity before the first pixel moves.
    final drag = position.drag(DragStartDetails(), () {});
    await frames(t);
    expect(probe.observe(), isNull);
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    drag.cancel();
    await frames(t);
    final settled = probe.observe()!;
    expect(settled.revision, before.revision);
    expect(settled.scrollOffset, before.scrollOffset);
    expect(settled, isNot(same(before)));
    stale();
    await frames(t);
    expect(probe.observe(), same(settled));
    expect(t.widget<FilledButton>(button).onPressed, isNotNull);
    await t.tap(button);
    await frames(t);
    expect(probe.observe()!.revision, settled.revision + 1);
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('Escape hides only the requested continuation control', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe(), handle = ReadingContinuationHandle();
    final client = MockClient((_) async => http.Response('{}', 200));
    final v = fixture();
    final state = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    await t.binding.setSurfaceSize(const Size(320, 390));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: state,
        fonts: v['capabilities'],
        viewportProbe: probe,
        continuation: handle,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    final before = probe.observe()!;
    final button = find.widgetWithText(FilledButton, '继续阅读');
    expect(handle.showControl(before), true);
    await frames(t);
    for (var attempt = 0; attempt < 5; attempt++) {
      if (FocusManager.instance.primaryFocus?.debugLabel ==
          'Reading continuation') {
        break;
      }
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await frames(t);
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Reading continuation',
    );
    final stale = t.widget<FilledButton>(button).onPressed!;
    await t.sendKeyDownEvent(LogicalKeyboardKey.space);
    await t.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await t.sendKeyUpEvent(LogicalKeyboardKey.space);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
    await frames(t);
    expect(button, findsOneWidget);
    expect(probe.observe(), same(before));
    await t.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await frames(t);
    expect(button, findsNothing);
    expect(find.byKey(text), findsOneWidget);
    expect(probe.observe(), same(before));
    stale();
    await frames(t);
    expect(probe.observe(), same(before));
    expect(handle.showControl(before), true);
    await frames(t);
    expect(button, findsOneWidget);
    for (var attempt = 0; attempt < 5; attempt++) {
      if (FocusManager.instance.primaryFocus?.debugLabel ==
          'Reading continuation') {
        break;
      }
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await frames(t);
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'Reading continuation',
    );
    await t.sendKeyDownEvent(LogicalKeyboardKey.escape);
    // Replace the control request without an intermediate rendered removal.
    expect(handle.hideControl(), true);
    expect(handle.showControl(before), true);
    await frames(t);
    await t.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await frames(t);
    expect(button, findsOneWidget);
    expect(probe.observe(), same(before));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await frames(t);
    expect(button, findsNothing);
    expect(probe.observe(), same(before));
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('one focus supports deliberate keyboard continuation', (t) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final probe = ReadingViewportProbe(), handle = ReadingContinuationHandle();
    final client = MockClient((_) async => http.Response('{}', 200));
    final v = fixture();
    final s = <String, dynamic>{
      ...v['state'] as Map<String, dynamic>,
      'anchor': {'blockId': 'first', 'scalarOffset': 0},
    };
    await t.binding.setSurfaceSize(const Size(320, 390));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    expect(
      await home.presentLocalReading(
        resource: v['resource'],
        state: s,
        fonts: v['capabilities'],
        viewportProbe: probe,
        continuation: handle,
      ),
      CreaturePresentationResult.shown,
    );
    await frames(t);
    final start = probe.observe()!;
    expect(handle.showControl(start), true);
    await frames(t);
    bool continuationHasFocus() {
      final primary = FocusManager.instance.primaryFocus;
      if (primary?.debugLabel == 'Reading continuation') return true;
      var onButton = false;
      primary?.context?.visitAncestorElements((e) {
        if (e.widget is FilledButton) {
          onButton = true;
          return false;
        }
        return true;
      });
      return onButton;
    }

    for (var attempt = 0; attempt < 5 && !continuationHasFocus(); attempt++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await frames(t);
    }
    expect(continuationHasFocus(), true);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await frames(t);
    final first = probe.observe()!;
    expect(first.revision, start.revision + 1);
    expect(
      continuationHasFocus(),
      true,
      reason: 'one continuation must not remove keyboard focus',
    );

    await t.sendKeyDownEvent(LogicalKeyboardKey.space);
    await frames(t);
    expect(probe.observe(), same(first));
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await t.binding.setSurfaceSize(const Size(390, 390));
    await frames(t);
    final reflow = probe.observe()!;
    expect(reflow.revision, first.revision);
    expect(continuationHasFocus(), true);
    await t.sendKeyUpEvent(LogicalKeyboardKey.space);
    await frames(t);
    expect(probe.observe(), same(reflow));

    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await frames(t);
    final second = probe.observe()!;
    expect(second.revision, start.revision + 2);
    expect(second.scrollOffset, greaterThan(reflow.scrollOffset));
    expect(continuationHasFocus(), true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    access.value = false;
    await frames(t);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await frames(t);
    expect(probe.observe(), isNull);
    expect(continuationHasFocus(), false);
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });

  testWidgets('actual app: default entry has no reader or automatic loading', (
    t,
  ) async {
    final home = CreatureHomeController();
    final requests = <String>[];
    final client = MockClient((r) async {
      requests.add(r.method);
      return http.Response('{}', 200);
    });
    expect(
      await present(home, fixture()),
      CreaturePresentationResult.notAttached,
    );
    await t.pumpWidget(SummonApp(controller: home, client: client));
    await frames(t);
    expect(find.byType(StandInAvatar), findsOneWidget);
    expect(await present(home, fixture()), CreaturePresentationResult.blocked);
    await frames(t);
    expect(find.byKey(cover), findsNothing);
    expect(requests, hasLength(1)); // existing usage lookup only
  });

  testWidgets(
    'explicit host opens cover and exact copied excerpt; no reader network or persistence',
    (t) async {
      final home = CreatureHomeController(), access = ValueNotifier(true);
      final requests = <String>[];
      final client = MockClient((r) async {
        requests.add(r.method);
        return http.Response('{}', 200);
      });
      await t.pumpWidget(
        SummonApp(controller: home, client: client, localReadingAccess: access),
      );
      await frames(t);
      final before = requests.length, v = fixture();
      final expected = (v['resource']['blocks'] as List)
          .map((b) => b['text'])
          .join('\n\n');
      expect(await present(home, v), CreaturePresentationResult.shown);
      v['resource']['blocks'][0]['text'] = 'not the approved snapshot';
      v['state']['anchor']['blockId'] = 'unknown';
      v['capabilities']['installedFontIds'].clear();
      await frames(t);
      expect(find.byKey(cover), findsOneWidget);
      expect(find.byKey(text), findsNothing);
      expect(
        await present(home, fixture()),
        CreaturePresentationResult.blocked,
      );
      await t.tap(find.byKey(open));
      await frames(t);
      expect(t.widget<RichText>(find.byKey(text)).text.toPlainText(), expected);
      await t.pageBack();
      await frames(t);
      expect(find.byType(StandInAvatar), findsOneWidget);
      expect(requests, hasLength(before));
      await t.pumpWidget(const SizedBox.shrink());
      access.dispose();
    },
  );

  testWidgets(
    'revoke, foreground loss, and access replacement do not restore a reader',
    (t) async {
      final home = CreatureHomeController(),
          access = ValueNotifier(true),
          other = ValueNotifier(true);
      final client = MockClient((_) async => http.Response('{}', 200));
      Widget app(ValueNotifier<bool> a) =>
          SummonApp(controller: home, client: client, localReadingAccess: a);
      await t.pumpWidget(app(access));
      await frames(t);
      final v = fixture();
      expect(await present(home, v), CreaturePresentationResult.shown);
      await frames(t);
      final staleOpen = t.widget<FilledButton>(find.byKey(open)).onPressed!;
      access.value = false;
      staleOpen();
      access.value = true;
      await frames(t);
      expect(find.byKey(cover), findsNothing);
      expect(find.byKey(text), findsNothing);
      expect(await present(home, v), CreaturePresentationResult.shown);
      await frames(t);
      await t.pumpWidget(app(other));
      await frames(t);
      expect(find.byKey(cover), findsNothing);
      expect(await present(home, v), CreaturePresentationResult.shown);
      await frames(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await frames(t);
      expect(await present(home, v), CreaturePresentationResult.blocked);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await frames(t);
      expect(find.byKey(cover), findsNothing);
      expect(find.byKey(text), findsNothing);
      expect(find.byType(StandInAvatar), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      access.dispose();
      other.dispose();
    },
  );

  testWidgets('invalid content digest rejected without replacing home', (
    t,
  ) async {
    final home = CreatureHomeController(), access = ValueNotifier(true);
    final client = MockClient((_) async => http.Response('{}', 200));
    await t.pumpWidget(
      SummonApp(controller: home, client: client, localReadingAccess: access),
    );
    await frames(t);
    final v = fixture();
    v['resource']['blocks'][0]['text'] = 'different';
    expect(await present(home, v), CreaturePresentationResult.unavailable);
    expect(find.byType(StandInAvatar), findsOneWidget);
    expect(find.byKey(cover), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });
}
