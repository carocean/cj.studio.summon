import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {SceneLab} from '../../../runtime/src/scene.js';
import {compileInteractionProposal} from '../../../runtime/src/interaction-proposal.js';

const dir=mkdtempSync(join(tmpdir(),'narrow-ui-host-'));
const scene=new SceneLab(join(dir,'core.sqlite'),join(dir,'sink.sqlite'));
try {
 const {program}=compileInteractionProposal({kind:'form',title:'访客登记表',fields:[
  {key:'name',label:'访客姓名',type:'text',required:true},
  {key:'address',label:'地址',type:'text',required:false},
  {key:'detail',label:'备注',type:'multiline',required:false},
 ]});
 const id='sample-draft',ctx=scene.captureSenseContext();
 scene.createInteraction({sessionId:id,commandId:'fixture-create',context:ctx,program,source:{kind:'host-declaration',referenceId:'fixture',modelId:null}});
 scene.editInteraction({sessionId:id,commandId:'fixture-edit',expectedRevision:1,changes:{name:'Already entered'}});
 const view=scene.readInteraction({sessionId:id});
 const request={sessionId:id,expectedRevision:view.revision,keepFieldIds:['name','detail']};
 const preview=scene.previewNarrowInteraction(request);
 assert.deepEqual(scene.readInteraction({sessionId:id}),view);
 if (process.argv[2]) {
  const decision=JSON.parse(process.argv[2]);
  assert.deepEqual(decision,{...request,projectedDigest:preview.projectedProgramDigest});
  const result=scene.narrowInteraction({...request,commandId:'fixture-confirm',confirmation:'keep-only-these-fields'});
  assert.equal(result.ack.programDigest,preview.projectedProgramDigest);
  process.stdout.write(JSON.stringify(scene.readInteraction({sessionId:id})));
 } else process.stdout.write(JSON.stringify({view,preview}));
} finally {
 scene.close();rmSync(dir,{recursive:true,force:true});
}
