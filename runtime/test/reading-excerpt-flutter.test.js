import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {compileUtf8Excerpt} from '../src/utf8-excerpt.js';
import {createReadingState, updateReadingAnchor, updateReadingPresentation} from '../src/reading-surface.js';

const fixture = new URL('../../app/test/fixtures/reading_excerpt_fidelity.json', import.meta.url);

test('real UTF-8 excerpt and canonical state agree with the Flutter fidelity fixture', () => {
  // Synthetic text, not an excerpt from an actual edition. The omitted prefix
  // and gap are not display text and must not enter the source anchor math.
  const text = '甲𠀀乙\uFE00\r\n丙';
  const bytes = Buffer.from('\uFEFF' + text + '省略丁');
  const selection = {
    resourceId: 'synthetic-fidelity',
    provenance: {kind: 'host-declared', referenceId: 'synthetic-bytes'},
    ranges: [
      {blockId: 'first', startByte: 3, endByte: 21},
      {blockId: 'second', startByte: 27, endByte: 30},
    ],
  };
  const {resource, evidence} = compileUtf8Excerpt(bytes, selection);
  assert.deepEqual(resource.blocks.map(b => b.text), [text, '丁']);
  assert.equal(evidence.leadingBom, true);
  // The same byte (17) is legal as an internal scalar anchor but not as a
  // selected range boundary because it splits CRLF.
  for (const [startByte, endByte] of [[3, 17], [17, 21]]) {
    assert.throws(() => compileUtf8Excerpt(bytes, {
      ...selection, ranges: [{blockId: 'first', startByte, endByte}],
    }), /excerpt_split_boundary/);
  }
  const capabilities = {installedFontIds: ['SummonPreviewSC']};
  const initial = createReadingState(resource, {
    background: '#ffffff', fontRef: 'SummonPreviewSC',
    textScalePermille: 1000, flow: 'scroll', pageControls: false,
  }, capabilities);
  const vectors = [
    ['first', 0, 3, 0, 0],
    ['first', 2, 10, 3, 3],
    ['first', 3, 13, 4, 3],
    ['first', 5, 17, 6, 5],
    ['first', 7, 21, 8, 8],
    ['second', 0, 27, 0, 0],
  ].map(([blockId, scalarOffset, absoluteByte, utf16, caret]) => {
    const state = updateReadingAnchor(resource, initial, {
      expectedRevision: initial.revision, anchor: {blockId, scalarOffset},
    });
    const pink = updateReadingPresentation(resource, state, {
      expectedRevision: state.revision,
      changes: {background: '#ffc0cb', textScalePermille: 1800},
    }, capabilities);
    const block = resource.blocks.find(b => b.id === blockId);
    const range = evidence.ranges.find(r => r.blockId === blockId);
    const prefix = [...block.text].slice(0, scalarOffset).join('');
    assert.equal(range.startByte + Buffer.byteLength(prefix), absoluteByte);
    assert.equal(prefix.length, utf16);
    return {state, pink, absoluteByte, utf16, caret};
  });
  const expected = {resource, evidence, capabilities, vectors};
  assert.deepEqual(JSON.parse(readFileSync(fixture, 'utf8')), expected);
});
