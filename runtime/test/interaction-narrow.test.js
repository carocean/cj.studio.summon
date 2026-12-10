import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {SceneLab} from '../src/scene.js';
import {createSceneServer} from '../src/scene-server.js';
import {compileInteractionProposal} from '../src/interaction-proposal.js';

function fixture(t) {
 const dir = mkdtempSync(join(tmpdir(), 'narrow-interaction-'));
 let now = 1000;
 const open = () => new SceneLab(join(dir,'core.sqlite'), join(dir,'sink.sqlite'), {clock:() => now});
 let scene = open();
 t.after(() => { scene.close(); rmSync(dir,{recursive:true,force:true}); });
 // Model-shaped but fictional fields; none are prefilled by the proposal.
 const {program} = compileInteractionProposal({kind:'form',title:'读书心得',fields:[
  {key:'title',label:'书名',type:'text',required:true},
  {key:'address',label:'地址',type:'text',required:false},
  {key:'notes',label:'心得',type:'multiline',required:false},
  {key:'kind',label:'分类',type:'choice',required:false,choices:['长篇','短篇']},
 ]});
 const sessionId = 'note-draft', source={kind:'model-proposal',referenceId:'fixture',modelId:'not-a-real-model'};
 const request = {sessionId,expectedRevision:1,commandId:'narrow-1',
                  keepFieldIds:['notes','title'],confirmation:'keep-only-these-fields'};
 scene.createInteraction({sessionId,commandId:'create-1',context:scene.captureSenseContext(),program,source});
 return {get scene(){return scene;},request,sessionId,source,program,
         reopen(){scene.close();scene=open();},expire(){now+=300000;}};
}

test('host field decision narrows only at the exact draft revision without saving or changing field semantics',t=>{
 const f=fixture(t),r=f.request;
 f.scene.editInteraction({sessionId:r.sessionId,expectedRevision:1,commandId:'edit-title',changes:{title:'长街夜读'}});
 const stale=()=>f.scene.narrowInteraction(r);
 assert.throws(stale,{code:'interaction_revision_conflict'});
 assert.equal(f.scene.queryInteraction({commandId:r.commandId}).status,'not_started');
 const updated={...r,expectedRevision:2};
 const result=f.scene.narrowInteraction(updated);
 assert.equal(result.ack.fact,'interaction_program_narrowed');
 const view=f.scene.readInteraction({sessionId:r.sessionId});
 assert.equal(view.program.parentDigest,f.program.programDigest);
 assert.equal(view.program.revision,2);
 assert.deepEqual(view.program.declaration.fields,[f.program.declaration.fields[0],f.program.declaration.fields[2]]);
 assert.deepEqual(view.draft.values,{title:'长街夜读',notes:null});
 assert.deepEqual(view.source,f.source);
 assert.equal(view.program.authorityGranted,false);
 assert.equal(view.program.semanticsVerified,false);
 assert.equal(view.saveCount,0);
 assert.throws(()=>f.scene.editInteraction({sessionId:r.sessionId,expectedRevision:view.revision,
  commandId:'edit-removed',changes:{address:'本不应填写'}}),{code:'invalid_shape'});
 f.reopen();
 assert.equal(f.scene.narrowInteraction(updated).replayed,true);
 assert.deepEqual(f.scene.readInteraction({sessionId:r.sessionId}),view);
});

test('exact authorization boundaries: cannot widen, clear populated data or turn text into a field decision',t=>{
 const f=fixture(t),r=f.request;
 for(const mutation of [
  {keepFieldIds:['name']},{keepFieldIds:[]},{keepFieldIds:['title','title']},
  {keepFieldIds:['title','address','notes','kind']},{keepFieldIds:'只留下书名'},
  {confirmation:'recognized-speech'},{text:'只留下书名'},
  {required:false},{keepFieldIds:['title'],source:{kind:'host-declaration'}},
 ]) {
  assert.throws(()=>f.scene.narrowInteraction({...r,...mutation}));
  assert.equal(f.scene.queryInteraction({commandId:r.commandId}).status,'not_started');
 }
 f.scene.editInteraction({sessionId:r.sessionId,expectedRevision:1,commandId:'edit-address',changes:{address:'已有的测试输入'}});
 assert.throws(()=>f.scene.narrowInteraction({...r,expectedRevision:2}),{code:'interaction_value_would_be_lost'});
 assert.equal(f.scene.readInteraction({sessionId:r.sessionId}).draft.values.address,'已有的测试输入');
 assert.equal(f.scene.queryInteraction({commandId:r.commandId}).status,'not_started');
 f.expire();
 assert.throws(()=>f.scene.narrowInteraction({...r,expectedRevision:2}),{code:'interaction_session_expired'});
});

test('trusted field narrowing is not an HTTP or model-proposal operation',async t=>{
 const f=fixture(t);
 assert.throws(()=>compileInteractionProposal({kind:'narrow',keepFieldIds:['title']}));
 const server=createSceneServer(f.scene);
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 try{
  const base='http://127.0.0.1:' + server.address().port;
  const response=await fetch(base+'/scene/interaction-narrow',{method:'POST',
   headers:{'content-type':'application/json','x-summon-lab':'synthetic'},body:JSON.stringify(f.request)});
  assert.equal(response.status,404);
  assert.equal(f.scene.readInteraction({sessionId:f.sessionId}).revision,1);
 }finally{await new Promise(resolve=>server.close(resolve));}
});

test('narrowing leaves saved snapshots unchanged and old confirmations cannot cross a scene change',t=>{
 const f=fixture(t),r=f.request;
 f.scene.editInteraction({sessionId:r.sessionId,expectedRevision:1,commandId:'edit-required',changes:{title:'书摘'}});
 const saved=f.scene.saveInteraction({sessionId:r.sessionId,expectedRevision:2,commandId:'save-separate',confirmation:'save-local-draft'});
 const before=f.scene.readSavedInteraction({noteId:saved.ack.noteId});
 const updated={...r,expectedRevision:3};
 const narrowed=f.scene.narrowInteraction(updated);
 assert.equal(f.scene.readInteraction({sessionId:r.sessionId}).saveCount,1);
 assert.deepEqual(f.scene.readSavedInteraction({noteId:saved.ack.noteId}),before);
 f.scene.selectCreature({creatureId:'work'});
 f.scene.selectCreature({creatureId:'companion'});
 assert.throws(()=>f.scene.narrowInteraction({...updated,commandId:'new-choice',
  expectedRevision:narrowed.ack.revision,keepFieldIds:['title']}),{code:'interaction_context_changed'});
 assert.equal(f.scene.narrowInteraction(updated).replayed,true);
 assert.equal(f.scene.currentInteraction(),null);
 assert.deepEqual(f.scene.readSavedInteraction({noteId:saved.ack.noteId}),before);
});
