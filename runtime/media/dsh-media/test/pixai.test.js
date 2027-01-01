import test from 'node:test';
import assert from 'node:assert/strict';
import { createMediaClient, providerEndpoint } from '../src/adapters.js';
import { CATALOG } from '../src/config.js';

const profile = 'pixai-image';
const service = { profile, baseUrl: CATALOG.profiles[profile].origin };
const request = { model: CATALOG.models.find(model => model.profile === profile), prompt: '猫', n: 1, service };
const create = task => ({ data: { createGenerationTask: { id: '901', status: 'queued', ...task } } });
const completed = { status: 'completed', outputs: { mediaId: '902' } };
const media = id => ({ data: { media: { id, urls: [{ variant: 'PUBLIC', url: 'https://result.example/image.png' }] } } });

async function run(t, replies, controller = new AbortController()) {
  let creates = 0;
  const transport = async (url, options) => {
    if (JSON.parse(options.body).query.startsWith('mutation')) creates++;
    if (!replies.length) throw new Error('unexpected wire request');
    const reply = replies.shift();
    if (typeof reply === 'function') return reply();
    return { status: 200, body: Buffer.from(JSON.stringify(reply)) };
  };
  t.after(() => {
    assert.equal(creates, 1);
    assert.equal(replies.length, 0);
  });
  return createMediaClient({ transport }).create(request, [], 'secret', { signal: controller.signal });
}

test('PixAI single output uses only the matched public original', async t => {
  const output = await run(t, [create(completed), media('902')]);
  assert.deepEqual(output.images, [{ url: 'https://result.example/image.png' }]);
});

for (const [label, replies, code] of [
  ['lost submission', [() => { throw new Error('secret'); }], 'submission_unknown'],
  ['ambiguous error', [{ errors: [{ message: 'secret' }] }], 'submission_unknown'],
  ['GraphQL authentication error', [{ errors: [{ extensions: { code: 'UNAUTHENTICATED' }, message: 'secret' }] }], 'authentication'],
  ['failed task', [create({ status: 'failed' })], 'generation_failed'],
  ['mismatched task', [create(), { data: { task: { ...completed, id: '999' } } }], 'remote_may_continue'],
  ['wrong media', [create(completed), media('903')], 'response'],
  ['partial batch', [create({ status: 'completed', outputs: { batch: [] } })], 'response'],
]) {
  test('PixAI never replays or exposes provider details on ' + label, async t => {
    await assert.rejects(run(t, replies), error => error.code === code && !error.message.includes('secret'));
  });
}

test('PixAI stops polling if the caller aborts after submission', async t => {
  const controller = new AbortController();
  await assert.rejects(run(t, [create(), () => { controller.abort(); throw new Error('aborted'); }], controller),
    { code: 'remote_may_continue' });
});

test('PixAI cannot send credentials to another origin or over HTTP', () => {
  for (const baseUrl of ['http://api.pixai.art', 'https://api.pixai.art.invalid', 'https://api.pixai.art:8443']) {
    assert.throws(() => providerEndpoint({ ...service, baseUrl }, '/graphql'), { code: 'unsafe_url' });
  }
});
