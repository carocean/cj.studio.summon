import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {SceneLab} from '../src/scene.js';
import {compileReadingResource} from '../src/reading-surface.js';

const visual = {
  background: '#fff7e8', fontRef: 'SummonPreviewSC', textScalePermille: 1000,
  flow: 'scroll', pageControls: false,
};
function setup(t) {
  const dir = mkdtempSync(join(tmpdir(), 'summon-reading-host-edits-'));
  const core = join(dir, 'core');
  const options = {readingOptions: {installedFontIds: ['SummonPreviewSC', 'LocalFixtureFont']}};
  const lab = new SceneLab(core, join(dir, 'sink'), options);
  const db = new DatabaseSync(core, {readOnly: true});
  t.after(() => {
    db.close();
    lab.close();
    rmSync(dir, {recursive: true, force: true});
  });
  const r = compileReadingResource({
    schema: 'reading-resource.v1', resourceId: 'fixture',
    provenance: {kind: 'host-declared', referenceId: 'local-test'},
    blocks: [{id: 'opening', text: '先行'}, {id: 'excerpt', text: '甲𠀀乙\uFE00\r\n丙'}],
  });
  const ref = {resourceId: r.resourceId, contentDigest: r.contentDigest};
  lab.installReadingResource(r);
  const access = (enabled, expectedGeneration) =>
    lab.configureReadingAccess({...ref, enabled, expectedGeneration});
  access(true, 0);
  const view = {epoch: lab.readingState().epoch, viewId: 'live'};
  const state = () => lab.readReading(view).state;
  const open = {commandId: 'open', ...view, ...ref, presentation: visual};
  lab.openReading(open);
  const persisted = () => ['resources', 'commands', 'events'].map(
    name => db.prepare('SELECT * FROM ' + name).all(),
  );
  return {lab, r, view, access, state, open, persisted};
}

test('explicit in-process reading position then appearance change preserves exact Unicode anchor and source', t => {
  const {lab, r, view, state, persisted} = setup(t);
  const before = persisted(), usage = lab.usage();
  const anchor = {blockId: 'excerpt', scalarOffset: 3};
  const move = {...view, commandId: 'move', expectedRevision: 1, anchor};
  const moved = lab.moveLocalReadingAnchor(move);
  assert.equal(moved.ack.revision, 2);
  assert.deepEqual(state().presentation, visual);
  assert.deepEqual(state().anchor, anchor);
  const paint = {...view, commandId: 'paint', expectedRevision: 2,
    changes: {background: '#ffc0cb', fontRef: 'LocalFixtureFont', textScalePermille: 1250}};
  const painted = lab.updateLocalReadingAppearance(paint);
  assert.equal(painted.ack.revision, 3);
  assert.deepEqual(state().presentation, {...visual, ...paint.changes});
  assert.deepEqual(state().anchor, anchor);
  assert.equal(state().contentDigest, r.contentDigest);
  assert.deepEqual(lab.readReading(view).resource.blocks, r.blocks);
  assert.deepEqual(Object.keys(painted.ack).sort(), [
    'accessGeneration', 'contentDigest', 'epoch', 'fact',
    'resourceId', 'revision', 'viewId',
  ]);
  assert.deepEqual(lab.updateLocalReadingAppearance(paint), {replayed: true, ack: painted.ack});
  assert.throws(() => lab.updateLocalReadingAppearance({
    ...paint, changes: {background: '#554433'},
  }), /reading_command_conflict/);
  assert.equal(lab.queryReading({epoch: view.epoch, commandId: paint.commandId}).status, 'completed');
  assert.deepEqual(persisted(), before);
  assert.deepEqual(lab.usage(), usage);
});

test('rejects stale moves, unsupported appearance and view substitution without writes', t => {
  const {lab, view, state} = setup(t);
  const step = {...view, commandId: 'step', expectedRevision: 1};
  const paint = {...step, changes: {background: '#ffc0cb'}};
  for (const changes of [{}, {flow: 'paged'}, {pageControls: true}, {anchor: {}},
    {fontRef: 'MissingFont'}, {background: 'url(example)'}, {textScalePermille: 2001}]) {
    assert.throws(() => lab.updateLocalReadingAppearance({...paint, changes}));
  }
  assert.throws(() => lab.updateLocalReadingAppearance({...paint, ownerId: 'other'}));
  assert.throws(() => lab.updateLocalReadingAppearance({...paint, epoch: 'old'}), /reading_instance_lost/);
  assert.throws(() => lab.updateLocalReadingAppearance({...paint, viewId: 'other'}), /reading_view_not_found/);
  assert.throws(() => lab.moveLocalReadingAnchor({...step, anchor: {blockId: 'excerpt', scalarOffset: 99}}), /invalid_reading_anchor/);
  assert.equal(state().revision, 1);
  assert.equal(lab.queryReading({epoch: view.epoch, commandId: step.commandId}).status, 'not_started');
  lab.updateLocalReadingAppearance(paint);
  assert.throws(() => lab.moveLocalReadingAnchor({
    ...step, commandId: 'late', anchor: {blockId: 'excerpt', scalarOffset: 3},
  }), /reading_revision_conflict/);
  assert.deepEqual(state().anchor, {blockId: 'opening', scalarOffset: 0});
});

test('withdrawal or closed view rejects new edits without replaying old content', t => {
  const {lab, view, access, open} = setup(t);
  const first = {...view, commandId: 'first', expectedRevision: 1, changes: {background: '#ffc0cb'}};
  const ack = lab.updateLocalReadingAppearance(first).ack;
  const late = {...view, commandId: 'late', expectedRevision: 2, anchor: {blockId: 'opening', scalarOffset: 1}};
  access(false, 1);
  assert.throws(() => lab.moveLocalReadingAnchor(late), /reading_access_denied/);
  assert.deepEqual(lab.updateLocalReadingAppearance(first), {replayed: true, ack});
  access(true, 2);
  assert.throws(() => lab.moveLocalReadingAnchor(late), /reading_access_changed/);
  lab.closeReading({...view, commandId: 'close', expectedRevision: 2});
  assert.throws(() => lab.moveLocalReadingAnchor(late), /reading_view_closed/);
  const newView = {...view, viewId: 'fresh'};
  lab.openReading({...open, ...newView, commandId: 'fresh'});
  assert.equal(lab.readReading(newView).state.revision, 1);
  assert.deepEqual(lab.readReading(newView).state.presentation, visual);
  assert.deepEqual(lab.readReading(newView).state.anchor, {blockId: 'opening', scalarOffset: 0});
});
