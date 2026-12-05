import assert from 'node:assert/strict';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {performance} from 'node:perf_hooks';
import {compileUtf8Excerpt as candidate} from '../src/utf8-excerpt.js';

assert.equal(process.argv.length,3,'Supply the baseline utf8-excerpt.js path');
const {compileUtf8Excerpt:baseline}=await import(pathToFileURL(resolve(process.argv[2])).href);
const cap=8*1024*1024;
const sample='甲乙丙丁😀e\u0301\r\n';
const count=Math.floor(cap/Buffer.byteLength(sample));
const chinese=Buffer.from(sample.repeat(count));
const ascii=Buffer.alloc(cap,65);
const median=xs=>[...xs].sort((a,b)=>a-b)[Math.floor(xs.length/2)];
for(const [label,input,endByte] of [['mixed',chinese,Buffer.byteLength(sample)],['ascii',ascii,16]]){
 const selection={resourceId:'benchmark',provenance:{kind:'host-declared',referenceId:'synthetic'},ranges:[{blockId:'first',startByte:0,endByte}]};
 assert.deepEqual(candidate(input,selection),baseline(input,selection));
 const variants=[baseline,candidate],measurements=[[],[]],iterations=6;
 for(const compile of variants)for(let i=0;i<6;i++)compile(input,selection);
 // Alternate cold-to-warm order across paired rounds.
 for(let round=0;round<9;round++)for(const index of round%2?[1,0]:[0,1]){
  const start=performance.now();
  for(let i=0;i<iterations;i++)variants[index](input,selection);
  measurements[index].push((performance.now()-start)/iterations);
 }
 const [before,after]=measurements.map(median);
 console.log(JSON.stringify({label,bytes:input.length,excerptBytes:endByte,unit:'ms/call',rounds:9,iterationsPerRound:iterations,baseline:before,candidate:after,improvementPct:100*(1-after/before)}));
}
