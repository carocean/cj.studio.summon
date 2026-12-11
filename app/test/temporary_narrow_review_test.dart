import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:summon_app/interaction_contract.dart';
import 'package:summon_app/scene_experiment.dart';
import 'package:summon_app/temporary_interaction.dart';

import 'temporary_interaction_test.dart' show Backend;

Future<Map<String, dynamic>> host([Map<String, dynamic>? decision]) async {
  final output = await Process.run('node', [
    '--no-warnings',
    'test/fixtures/make-narrow-review.mjs',
    if (decision != null) jsonEncode(decision),
  ]);
  expect(output.exitCode, 0, reason: output.stderr.toString());
  return jsonDecode(output.stdout as String) as Map<String, dynamic>;
}

Future<void> mount(
  WidgetTester t,
  Backend backend,
  ValueNotifier<Object?>? review,
  List<InteractionNarrowReview> decisions, {
  ValueNotifier<bool>? access,
  InteractionDraftState? recovery,
}) async {
  await t.pumpWidget(
    MaterialApp(
      home: TemporaryInteractionSheet(
        api: SceneExperimentApi(backend.client),
        sessionId: backend.view['sessionId'],
        contextBinding: Map<String, dynamic>.from(backend.view['context']),
        recovery: recovery ?? InteractionDraftState(),
        access: access,
        narrowReview: review,
        onNarrowReviewDecision: decisions.add,
      ),
    ),
  );
  await t.pumpAndSettle();
}

const card = Key('interaction-narrow-review');
const confirm = Key('interaction-narrow-confirm');
const decline = Key('interaction-narrow-decline');

Future<void> tapReview(WidgetTester t, Key key) async {
  final button = find.byKey(key);
  await t.ensureVisible(button);
  await t.tap(button);
  await t.pumpAndSettle();
}

void main() {
  test('exact host projection validates; swaps, reprioritization and value data fail', () async {
    final input = await host(), view = input['view'] as Map<String, dynamic>;
    final raw = input['preview'] as Map<String, dynamic>;
    expect(validatedNarrowReview(raw, view)?.removed.single.id, 'address');
    for (final edit in <void Function(Map<String, dynamic>)>[
      (p) => p['sessionId'] = 'another',
      (p) => p['expectedRevision'] = 2.0,
      (p) => p['expectedRevision'] = 3,
      (p) => p['currentProgramDigest'] = 'sha256:${'0' * 64}',
      (p) => p['projectedProgramDigest'] = 'sha256:${'a' * 64}',
      (p) => p['retain'][0]['label'] = 'Different',
      (p) => p['retain'] = (p['retain'] as List).reversed.toList(),
      (p) => p['remove'][0]['id'] = 'name',
      (p) => p['authorityGranted'] = true,
      (p) => p['values'] = {'name': 'Do not display this'},
    ]) {
      final changed = jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
      edit(changed);
      expect(validatedNarrowReview(changed, view), isNull);
    }
  });

  testWidgets(
    'actual host preparation remains local until one explicit reviewed choice',
    (t) async {
      final input = (await t.runAsync(host))!;
      final backend = Backend()..view = input['view'];
      final decisions = <InteractionNarrowReview>[];
      final source = ValueNotifier<Object?>(input['preview']);
      final recovery = InteractionDraftState();
      await mount(t, backend, source, decisions, recovery: recovery);
      expect(find.byKey(card), findsOneWidget);
      expect(find.text('保留：访客姓名、备注'), findsOneWidget);
      expect(find.text('移除：地址'), findsOneWidget);
      expect(decisions, isEmpty);
      expect(backend.writes, isEmpty);
      await tapReview(t, confirm);
      expect(decisions, hasLength(1));
      expect(find.byKey(card), findsNothing);
      expect(backend.writes, isEmpty);
      source.value = Map<String, dynamic>.from(input['preview']);
      await t.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      await mount(t, backend, source, decisions, recovery: recovery);
      expect(find.byKey(card), findsNothing);
      final choice = decisions.single;
      final result = (await t.runAsync(
        () => host({
          'sessionId': choice.sessionId,
          'expectedRevision': choice.revision,
          'keepFieldIds': choice.retained.map((f) => f.id).toList(),
          'projectedDigest': choice.projectedDigest,
        }),
      ))!;
      expect(result['draft']['values'], {
        'name': 'Already entered',
        'detail': null,
      });
      expect(result['saveCount'], 0);
      await t.pumpWidget(const SizedBox.shrink());
      backend.client.close();
      source.dispose();
    },
  );

  testWidgets(
    'decline makes no host decision; a default sheet renders no card',
    (t) async {
      final input = (await t.runAsync(host))!;
      final backend = Backend()..view = input['view'];
      final decisions = <InteractionNarrowReview>[];
      await mount(t, backend, null, decisions);
      expect(find.byKey(card), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      final source = ValueNotifier<Object?>(input['preview']);
      await mount(t, backend, source, decisions);
      await tapReview(t, decline);
      expect(find.byKey(card), findsNothing);
      expect(decisions, isEmpty);
      expect(backend.writes, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
      backend.client.close();
      source.dispose();
    },
  );

  testWidgets(
    'revocation before the next paint cannot use the old visible confirmation',
    (t) async {
      final input = (await t.runAsync(host))!;
      final backend = Backend()..view = input['view'];
      final decisions = <InteractionNarrowReview>[];
      final source = ValueNotifier<Object?>(input['preview']);
      final access = ValueNotifier<bool>(true);
      await mount(t, backend, source, decisions, access: access);
      final button = find.byKey(confirm);
      await t.ensureVisible(button);
      source.value = null;
      await t.tap(button);
      await t.pumpAndSettle();
      expect(decisions, isEmpty);
      source.value = input['preview'];
      await t.pumpAndSettle();
      expect(find.byKey(card), findsOneWidget);
      access.value = false;
      await t.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      expect(backend.writes, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
      backend.client.close();
      source.dispose();
      access.dispose();
    },
  );

  testWidgets(
    'dirty local edit hides review; updating the revision does not revive it',
    (t) async {
      final input = (await t.runAsync(host))!;
      final backend = Backend()..view = input['view'];
      final decisions = <InteractionNarrowReview>[];
      final source = ValueNotifier<Object?>(input['preview']);
      await mount(t, backend, source, decisions);
      expect(find.byKey(card), findsOneWidget);
      final address = find.byKey(const Key('interaction-address'));
      await t.ensureVisible(address);
      await t.enterText(address, 'Local input');
      await t.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      await tapReview(t, const Key('interaction-update'));
      expect(backend.writes.single['action'], 'interaction-edit');
      expect(find.byKey(card), findsNothing);
      expect(decisions, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
      backend.client.close();
      source.dispose();
    },
  );
}
