import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, readFileSync, readdirSync, rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {LocalSenseProcessor} from '../../server/src/perception.js';
import {SceneLab} from '../src/scene.js';
import {localSenses} from '../src/local-senses.js';
import {createSceneServer} from '../src/scene-server.js';

const marker = 'SUMMON VISION 42';
const fixtureCode = `
import sys
from PIL import Image, ImageDraw, ImageFont
image = Image.new('RGBA', (740, 180), (0, 0, 0, 0))
font = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', 58)
ImageDraw.Draw(image).text((20, 40), 'SUMMON VISION 42', fill=(0, 0, 0, 255), font=font)
image.save(sys.argv[1])
`;

function latch() {
 let release;
 const wait = new Promise(resolve => { release = resolve; });
 return {wait, release};
}

test('real OCR over SceneLab HTTP drops old vision results after creature switch, regrant or expiry', {
 skip: process.env.SENSE_VISION_LIFECYCLE_REAL !== '1',
 timeout: 30000,
}, async t => {
 const dir = mkdtempSync(join(tmpdir(), 'vision-lifecycle-'));
 let scene, senses, server, armed = null;
 let now = Date.now();
 const outstanding = new Set();
 const processImage = LocalSenseProcessor.prototype.process;
 t.mock.method(LocalSenseProcessor.prototype, 'process', async function(input) {
  const gate = armed;
  armed = null;
  const output = await processImage.call(this, input);
  if (gate) {
   gate.recognized.release(); // Do not synthesize or change the worker result.
   await gate.continue.wait;
  }
  return output;
 });
 function arm() {
  assert.equal(armed, null);
  const gate = {recognized:latch(), continue:latch()};
  armed = gate;
  outstanding.add(gate);
  return gate;
 }
 try {
  const file = join(dir, 'synthetic.png');
  execFileSync(process.env.SENSE_PYTHON || 'python3', ['-c', fixtureCode, file]);
  const media = {mimeType:'image/png', base64:readFileSync(file).toString('base64')};
  scene = new SceneLab(join(dir, 'core.sqlite'), join(dir, 'sink.sqlite'), {clock:() => now});
  senses = localSenses(scene, dir);
  server = createSceneServer(scene, {bridge:senses.bridge});
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  async function get(path) {
   const res = await fetch(base + path, {signal:AbortSignal.timeout(8000)});
   assert.equal(res.status, 200);
   return res.json();
  }
  async function post(path, body) {
   const res = await fetch(base + path, {
    method:'POST', headers:{'Content-Type':'application/json','X-Summon-Lab':'synthetic'},
    body:JSON.stringify(body), signal:AbortSignal.timeout(10000),
   });
   assert.equal(res.headers.get('cache-control'), 'no-store');
   return {status:res.status, body:await res.json()};
  }
  async function context() {
   const caps = await get('/scene/sense-capabilities');
   assert.equal(caps.capabilities.vision.available, true);
   return caps.context;
  }
  const sense = frame => post('/scene/sense', {context:frame, modality:'vision', language:'en', media});
  async function control(path, data) {
   const result = await post(path, data);
   assert.equal(result.status, 200, JSON.stringify(result.body));
  }
  function expectedObservation(result, frame) {
   assert.equal(result.status, 200, JSON.stringify(result.body));
   assert.equal(result.body.result.text, marker);
   assert.equal(result.body.result.engine, 'tesseract');
   assert.equal(result.body.result.realProcessing, true);
   assert.equal(result.body.event.status, 'observation');
   assert.equal(result.body.event.metadata.candidate, null);
   assert.deepEqual(result.body.event.frame, frame);
  }
  async function clean() {
   const state = await get('/scene/state');
   assert.equal(state.activity, null);
   assert.equal(JSON.stringify(state).includes(marker), false);
   assert.equal(readdirSync(join(dir, 'sensor-tmp')).length, 0);
   for (const name of readdirSync(dir).filter(x => /^(?:core\.sqlite(?:-wal)?|sink\.sqlite(?:-wal)?|sensor-authority\.json)$/.test(x))) {
    assert.equal(readFileSync(join(dir, name)).includes(Buffer.from(marker)), false, name);
   }
  }
  let frame = await context();
  expectedObservation(await sense(frame), frame);

  for (const [change, code] of [['switch-away-back','sensory_context_changed'],
                               ['revoke-regrant','creature_sensory_authority_changed'],
                               ['expiry','sensory_event_expired']]) {
   frame = await context();
   const gate = arm();
   // A failing HTTP request wins the race instead of hanging on the fixture barrier.
   const pending = sense(frame).then(value => ({value}), error => ({error}));
   await Promise.race([gate.recognized.wait, pending.then(result => {
    if (result.error) throw result.error;
    throw new Error('HTTP completed before the controlled OCR boundary');
   })]);
   if (change === 'switch-away-back') {
    await control('/scene/creature-select', {creatureId:'work'});
    await control('/scene/creature-select', {creatureId:'companion'});
   } else if (change === 'revoke-regrant') {
    for (const enabled of [false, true]) {
     const {registryRevision:expectedRevision} = await get('/scene/state');
     await control('/scene/creature-sense', {
      creatureId:'companion', modality:'vision', enabled, expectedRevision,
     });
    }
   } else {
    now += 30000; // Exact default lifetime; no wall-clock wait.
   }
   gate.continue.release();
   outstanding.delete(gate);
   const result = await pending;
   if (result.error) throw result.error;
   assert.deepEqual(result.value, {status:400, body:{error:code}});
   await clean();
   frame = await context();
   expectedObservation(await sense(frame), frame);
  }
  await clean();
 } finally {
  for (const gate of outstanding) gate.continue.release();
  if (server) await new Promise(resolve => server.close(resolve));
  senses?.close();
  scene?.close();
  rmSync(dir, {recursive:true, force:true});
 }
});
