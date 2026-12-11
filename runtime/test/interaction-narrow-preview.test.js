import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {SceneLab} from '../src/scene.js';
import {createSceneServer} from '../src/scene-server.js';
import {compileInteractionProposal} from '../src/interaction-proposal.js';

function mounted(t) {
 const dir=mkdtempSync(join(tmpdir(),'summon-preview-narrow-'));
 let now=100;
 const scene=new SceneLab(join(dir,'core.sqlite'),join(dir,'sink.sqlite'),{clock:()=>now});
 t.after(()=>{scene.close();rmSync(dir,{recursive:true,force:true});});
 const program=compileInteractionProposal({kind:'form',title:'访客登记表',fields:[
  {key:'name',label:'访客姓名',type:'text',required:true},
  {key:'address',label:'地址',type:'text',required:false},
  {key:'details',label:'备注',type:'multiline',required:false},
 ]}).program;
 const sessionId='sample-draft';
 scene.createInteraction({commandId:'sample-new',sessionId,context:scene.captureSenseContext(),program,source:{kind:'host-declaration',referenceId:'sample',modelId:null}});
 return {scene,sessionId,preview:{sessionId,expectedRevision:1,keepFieldIds:['details','name']},advance(ms){now+=ms;}};
}

test('preview is read-only, ordered and predicts exactly the explicitly confirmed narrow result',t=>{
 const f=mounted(t),{scene,sessionId}=f;
 scene.editInteraction({sessionId,commandId:'edit-name',expectedRevision:1,changes:{name:'Synthetic private value'}});
 const before=scene.readInteraction({sessionId});
 const request={...f.preview,expectedRevision:before.revision};
 const proposal=scene.previewNarrowInteraction(request);
 assert.deepEqual(proposal,{schema:'interaction-narrow-preview.v1',sessionId,expectedRevision:before.revision,
  currentProgramDigest:before.program.programDigest,projectedProgramDigest:proposal.projectedProgramDigest,
  retain:[{id:'name',label:'访客姓名'},{id:'details',label:'备注'}],remove:[{id:'address',label:'地址'}],
  authorityGranted:false});
 assert.match(proposal.projectedProgramDigest,/^sha256:[a-f0-9]{64}$/);
 assert.notEqual(proposal.currentProgramDigest,proposal.projectedProgramDigest);
 assert.equal(JSON.stringify(proposal).includes('Synthetic private value'),false);
 assert.deepEqual(scene.readInteraction({sessionId}),before);
 assert.equal(scene.queryInteraction({commandId:'apply-choice'}).status,'not_started');
 const result=scene.narrowInteraction({...request,commandId:'apply-choice',confirmation:'keep-only-these-fields'});
 assert.equal(result.ack.programDigest,proposal.projectedProgramDigest);
 const applied=scene.readInteraction({sessionId});
 assert.deepEqual(applied.draft.values,{name:'Synthetic private value',details:null});
 assert.equal(applied.saveCount,0);
});

test('omitted populated fields are never previewed as removable and stale reviews cannot change a draft',t=>{
 const f=mounted(t),{scene,sessionId}=f;
 const proposed=scene.previewNarrowInteraction(f.preview);
 assert.equal(proposed.expectedRevision,1);
 scene.editInteraction({sessionId,commandId:'edit-address',expectedRevision:1,changes:{address:'Already entered'}});
 const before=scene.readInteraction({sessionId});
 assert.throws(()=>scene.previewNarrowInteraction(f.preview),{code:'interaction_revision_conflict'});
 assert.throws(()=>scene.previewNarrowInteraction({...f.preview,expectedRevision:2}),{code:'interaction_value_would_be_lost'});
 assert.throws(()=>scene.narrowInteraction({...f.preview,commandId:'stale-choice',confirmation:'keep-only-these-fields'}),{code:'interaction_revision_conflict'});
 assert.equal(scene.queryInteraction({commandId:'stale-choice'}).status,'not_started');
 assert.deepEqual(scene.readInteraction({sessionId}),before);
 f.advance(300000);
 assert.throws(()=>scene.previewNarrowInteraction({...f.preview,expectedRevision:2}),{code:'interaction_session_expired'});
});

test('no unchanged, uncertain or text-derived selection enters the host preview contract',t=>{
 const {scene,preview,sessionId}=mounted(t);
 for(const change of [
  {keepFieldIds:['name','details','address']},{keepFieldIds:['name','name']},{keepFieldIds:[]},
  {keepFieldIds:['访客姓名']},{keepFieldIds:'只留访客姓名'},{text:'只留访客姓名'},
  {confirmation:'keep-only-these-fields'},{commandId:'to-be-ignored'},
 ]) assert.throws(()=>scene.previewNarrowInteraction({...preview,...change}));
 const before=scene.readInteraction({sessionId});
 scene.selectCreature({creatureId:'work'});
 scene.selectCreature({creatureId:'companion'});
 assert.throws(()=>scene.previewNarrowInteraction({...preview,expectedRevision:before.revision}),{code:'interaction_context_changed'});
});

test('read-only narrowing review is not an HTTP or model intent operation',async t=>{
 const {scene,preview}=mounted(t);
 assert.throws(()=>compileInteractionProposal({kind:'narrow-preview',keepFieldIds:['name']}));
 const server=createSceneServer(scene);
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 try{
  const r=await fetch('http://127.0.0.1:'+server.address().port+'/scene/interaction-narrow-preview',{
   method:'POST',headers:{'Content-Type':'application/json','X-Summon-Lab':'synthetic'},body:JSON.stringify(preview)});
  assert.equal(r.status,404);
 }finally{await new Promise(r=>server.close(r));}
});
