import {test} from 'node:test';
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import {createProactive,decodeGreeting} from '../bridge/dsh-go-bridge/lib/control/proactive.js';

const root = process.env.DSH_PACKAGE_ROOT;
const lib = name => import(pathToFileURL(`${root}/dsh-${name}/lib/index.js`));
const args = {op:'prepare', hidden:[], name:'小信使', clock:'12:00',style:'简短',model:'fixture',provider:'offline',test:true,sessionId:'test',key:'b'.repeat(32)};
const human = {role:'user', id:'human',source:{kind:'user'},content:[{type:'text',text:'聊聊爪爪邮局'}]};
const reply = '{"action":"send","messages":["你好。","今天试试小邮差？"]}';
function fixture(session, raw=reply) {
  let calls=0, time=Date.now();
  const agent={session,id:'test',model:{current:()=>args},phase:{kind:'idle',lastTurn:0},
    dshGoScreenInbox:()=>({queues:{'next-turn':[],'next-step':[]},claim:{pending:[],interrupted:[]}}),
    async runMaintenance(job){this.phase.kind='maintenance';try{return await job(new AbortController().signal);}finally{this.phase.kind='idle';}}};
  const services={agents:{get:()=>agent,turnBoundaryOf:()=>({openTurnStartSeq:null,lastTurn:agent.phase.lastTurn})},
    sessions:{flush:async()=>true},sessionController:{resolveAgent:async()=>({agent})},
    llm:{async *stream(request){calls++;assert.deepEqual(request.tools,[]);assert.match(request.messages[0].content[0].text,/爪爪邮局/);assert.doesNotMatch(request.messages[0].content[0].text,/private-setting/);
      yield {type:'text-delta',text:raw};yield {type:'finish',reason:{kind:'stop'}};}}};
  const create=()=>createProactive({get:key=>services[key]},()=>time);
  return {create,call:create(),agent,services,calls:()=>calls,advance:()=>{time+=31000;}};
}
function demo(raw) {
  const events=[{type:'system/message',data:{message:{content:[{type:'text',text:'private-setting'}]}}},{type:'user/message',data:human,time:Date.now()}];
  return fixture({seq:2,surface:{nodes:[0,1]},snapshotEvents:()=>events},raw);
}
test('invalid, skip, empty, excessive or fenced output is not displayed',()=>{
  for(const raw of ['oops','{}','{"action":"skip"}',...[[1],[],['a\nb'],['```'],Array(5).fill('x')].map(messages=>JSON.stringify({action:'send',messages}))])assert.equal(decodeGreeting(raw),null);
  assert.equal(decodeGreeting(reply),'你好。\n今天试试小邮差？');
});
test('busy, recent activity and disconnected clients do not call a provider',async()=>{
  const x=demo();assert.equal((await x.call({...args,test:false})).reason,'recent');
  assert.equal((await x.call({...args,hidden:[1]})).reason,'empty');
  assert.equal((await x.call({...args,ranges:[[0,1]]})).reason,'empty');
  assert.equal((await x.call({...args,ranges:[[1,0]]})).reason,'invalid');
  assert.equal((await x.call({...args,provider:'other'})).reason,'model-changed');
  assert.equal((await x.call(args,()=>false)).reason,'unavailable');x.agent.phase.kind='running';
  assert.equal((await x.call(args)).reason,'busy');assert.equal(x.calls(),0);
});
test('draft expires and stale, invalid or missing tickets never write',async()=>{
  const x=demo();const {ticket}=await x.call(args);
  assert.equal((await x.call({...args,op:'commit',ticket:'no'})).reason,'changed');x.advance();
  assert.equal((await x.call({...args,op:'commit',ticket})).reason,'changed');
  const second=await x.call(args);x.agent.session.seq++;
  assert.equal((await x.call({...args,op:'commit',ticket:second.ticket})).reason,'changed');
  assert.equal((await x.call({...args,op:'lookup'})).reason,'missing');assert.equal(x.calls(),2);
});
test('model silence leaves no message',async()=>assert.equal((await demo('{"action":"skip"}').call(args)).reason,'quiet'));
test('real DSH Session batch, cold replay and idempotent lookup',{skip:!root},async()=>{
  const {Session}=await lib('session-store');const {ArraySessionData}=await lib('session-data');const {buildSessionHeader}=await lib('session');
  const header=buildSessionHeader('test');
  const open=(events=[],mode='create')=>Session.fromData(new ArraySessionData({header,events,inheritedEventCount:0}),{mode});
  const session=open();session.append('user/message',human,{surfaceOp:'append'});
  const x=fixture(session);const {ticket}=await x.call(args);assert.ok(ticket);assert.equal(session.seq,1);
  const commit={...args,op:'commit',ticket};const saved=await x.call(commit);assert.equal(saved.status,'saved');
  assert.equal(session.seq,6);assert.deepEqual(session.surface.nodes,[0,3]);assert.equal(x.agent.phase.lastTurn,1);
  assert.equal(session.snapshotEvents()[3].data.message.id,'satoru-proactive:'+args.key);
  assert.deepEqual(await x.call(commit),saved);assert.equal(x.calls(),1);assert.equal(session.seq,6);
  const restored=open([...session.snapshotEvents()],'restore');const y=fixture(restored);
  assert.deepEqual(await y.call({...args,op:'lookup'}),saved);assert.equal(y.calls(),0);
  assert.equal(restored.snapshotEvents().filter(e=>e.type==='assistant/message').length,1);
});

test('native Agent persists a single independent turn and receives the next user reply',
  {skip: !process.env.DSH_PREFIX, timeout: 30000}, async t => {
  const {fixture: realEngine, events} = await import('./fixtures/input-receipts-runtime.mjs');
  const engine = await realEngine(t);
  const first = await engine.open();
  first.ctx.provide('sessionController',first.apiAgents);
  await first.submit('opening');
  await first.agent.whenIdle();
  const defaultStream = first.adapter.stream.bind(first.adapter);
  first.adapter.stream = async function* (options) {
    if (!options.system?.includes('主动消息')) { yield* defaultStream(options); return; }
    assert.equal(options.tools?.length ?? 0, 0);
    yield {type:'block-start', index:0, blockType:'text'};
    yield {type:'text-delta', index:0, text:reply};
    yield {type:'block-end', index:0, block:{type:'text',text:reply}};
    yield {type:'finish',reason:{kind:'stop'}};
  };
  const input={...args,sessionId:engine.id,provider:'input-receipts-fixture',model:'deterministic'};
  const run=createProactive(first.ctx);
  const ready=await run(input);
  assert.equal(ready.status,'ready',JSON.stringify(ready));
  const saved=await run({...input,op:'commit',ticket:ready.ticket});
  assert.equal(saved.status,'saved',JSON.stringify(saved));
  assert.equal(events(first.agent).filter(e=>e.type==='user/message'&&e.data.source.kind==='user').length,1);
  await first.close();
  const second=await engine.open({create:false});
  second.ctx.provide('sessionController',second.apiAgents);
  const lookup=await createProactive(second.ctx)({...input,op:'lookup'});
  assert.deepEqual(lookup,saved);
  await second.submit('reply');
  const {agent}=await second.apiAgents.resolveAgent(engine.id);
  await agent.whenIdle();
  assert.deepEqual(events(agent).filter(e=>e.type==='turn/start').map(e=>e.data.turn),[1,2,3]);
  assert.ok(JSON.stringify(second.adapter.requests.at(-1).messages).includes('今天试试小邮差'));
});
