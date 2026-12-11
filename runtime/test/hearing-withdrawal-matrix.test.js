import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtempSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {SceneLab} from '../src/scene.js';
import {createSceneServer} from '../src/scene-server.js';
import {localSenses} from '../src/local-senses.js';
import {compileInteractionProposal} from '../src/interaction-proposal.js';

const dir=process.env.SUMMON_TEST_WITHDRAWAL_MATRIX_DIR;
const fixtures=[
 ['withdraw-ended.wav','9e2a05437228461677e2f6a6ccf456dddf793aefbd8d335bc862d085438e78e8'],
 ['withdraw-short.wav','6d388c8da0b399509234d04fd400452d2960710d908bab62cbcecce5fb1b865b'],
 ['withdraw-long.wav','40cfa00833d5dd53f22646cd5a0abf9aaecee8530f1aacbdbf500ba3a60f8dec'],
];
const proposal=compileInteractionProposal({
 kind:'form',title:'读书心得',fields:[{key:'note',label:'心得',type:'text',required:false}],
});

// Verify ASR, the planner boundary, and actual state separately. This fixed
// planner deliberately keeps proposing a form even after a cancellation.
async function observe(name,wav,hasDraft){
 const work=mkdtempSync(join(tmpdir(),'summon-withdrawal-matrix-'));
 let scene,local,server,transcript,recognized,calls=0;
 try{
  scene=new SceneLab(join(work,'core.sqlite'),join(work,'sink.sqlite'));
  local=localSenses(scene,work,{interactionPlanner:{
   modelId:'controlled-form',generate:async ({text})=>{
    recognized=text;calls++;return {proposal,modelId:'controlled-form'};
   },
  }});
  server=createSceneServer(scene,{bridge:local.bridge});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  const post=(path,body)=>fetch(base+'/scene/'+path,{
   method:'POST',headers:{'Content-Type':'application/json','X-Summon-Lab':'synthetic'},
   body:JSON.stringify(body),signal:AbortSignal.timeout(15000),
  });
  const context=scene.captureSenseContext();
  let before;
  if(hasDraft){
   scene.createInteraction({
    sessionId:'prior',commandId:'prior-create',context,program:proposal.program,
    source:{kind:'model-proposal',referenceId:'prior-source',modelId:'fixture'},
   });
   const edited=await post('interaction-edit',{sessionId:'prior',expectedRevision:1,commandId:'prior-edit',changes:{note:'Synthetic existing value.'}});
   assert.equal(edited.status,200);
   before=scene.readInteraction({sessionId:'prior'});
  }else assert.equal(scene.currentInteraction(),null);
  const result=await post('sense',{context,modality:'hearing',language:'zh',media:{mimeType:'audio/wav',base64:wav.toString('base64')}});
  assert.equal(result.status,200);
  const observation=await result.json();
  assert.equal(observation.event.metadata.engine,'vosk');
  assert.equal(observation.event.metadata.realProcessing,true);
  assert.equal(observation.event.status,'observation');
  transcript=observation.result.text;
  const response=await post('interaction-generate',{eventId:observation.event.eventId,context:observation.event.frame});
  const payload=await response.json();
  const normalized=transcript.replace(/\s/g,'');
  if(name==='withdraw-ended.wav') assert.doesNotMatch(normalized,/不用了/);
  if(name==='withdraw-short.wav') assert.match(normalized,/不用了/);
  const summary={fixture:name,existingDraft:hasDraft,hasExactWithdrawal:normalized.includes('不用了'),transcript:normalized,http:response.status};
  if(name==='withdraw-short.wav'){
   assert.equal(calls,0);
   assert.equal(response.status,200);assert.equal(payload.kind,'none');
   assert.equal(payload.plannerInvoked,false);assert.equal(payload.creation,null);
   if(hasDraft)assert.deepEqual(scene.readInteraction({sessionId:'prior'}),before);
   else assert.equal(scene.currentInteraction(),null);
   summary.outcome=hasDraft?'withdrawn-old-draft-unchanged':'withdrawn-no-draft';
  }else if(hasDraft){
   assert.equal(calls,1);assert.equal(recognized,transcript);
   assert.equal(response.status,409);
   assert.deepEqual(payload,{error:'interaction_preserve_open_draft'});
   assert.equal(scene.currentInteraction().sessionId,'prior');
   assert.deepEqual(scene.readInteraction({sessionId:'prior'}),before);
   assert.equal(before.saveCount,0);
   summary.outcome='old-draft-unchanged';
  }else if(response.status===200&&payload.kind==='form'){
   assert.equal(calls,1);assert.equal(recognized,transcript);
   const fresh=scene.readInteraction({sessionId:payload.creation.ack.sessionId});
   assert.deepEqual(fresh.draft.values,{note:null});
   assert.equal(fresh.saveCount,0);
   summary.outcome='new-empty-draft';
  }else{
   // A future guard may choose a safe non-form outcome; do not bake a
   // semantically wrong draft into the required public behavior.
   assert.equal(response.status,200);
   assert.ok(['none','clarify'].includes(payload.kind));
   assert.equal(scene.currentInteraction(),null);
   summary.outcome=payload.kind;
  }
  console.log('withdrawal-matrix '+JSON.stringify(summary));
  return summary;
 }finally{
  if(server) await new Promise(resolve=>server.close(resolve));
  local?.close();scene?.close();
  rmSync(work,{recursive:true,force:true});
 }
}

test('characterize pinned Mandarin withdrawal across real ASR and scene draft states',{skip:!dir,timeout:120000},async()=>{
 for(const [name,expected] of fixtures){
  const wav=readFileSync(join(dir,name));
  assert.equal(createHash('sha256').update(wav).digest('hex'),expected);
  const kept=await observe(name,wav,true);
  const empty=await observe(name,wav,false);
  assert.equal(kept.transcript,empty.transcript);
 }
});
