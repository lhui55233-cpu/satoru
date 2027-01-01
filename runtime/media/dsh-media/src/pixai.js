// Wire format from @pixai-art/client 0.4.0. Keep IDs as strings (often > 2^53).
import { setTimeout as delay } from 'node:timers/promises';
import { checkAbort, fail } from './errors.js';

const fields = 'id status outputs';
const create = `mutation createGenerationTask($parameters: JSONObject!) {
  createGenerationTask(parameters: $parameters) { ${fields} }
}`;
const taskQuery = `query getTaskById($id: ID!) { task(id: $id) { ${fields} } }`;
const mediaQuery = 'query getMediaById($id: String!) { media(id: $id) { id urls { variant url } } }';
const validId = id => typeof id === 'string' && /^[\w:-]{1,256}$/.test(id);

export function pixaiGeneration(modelId, prompts, batchSize, size) {
  const [width, height] = size.split('x').map(Number);
  return { query: create, variables: { parameters: { modelId, prompts, batchSize, width, height } } };
}

function result(value, creating) {
  // GraphQL can return errors and partial data together with HTTP 200.
  if (value?.errors?.length) {
    const code = value.errors[0]?.extensions?.code;
    if (code === 'UNAUTHENTICATED' || code === 'FORBIDDEN') fail('authentication');
    if (code === 'BAD_USER_INPUT') fail('invalid_request');
    if (code === 'RATE_LIMITED') fail('rate_limit');
    fail(creating ? 'submission_unknown' : 'response');
  }
  return value?.data;
}

export async function pixaiImages(value, count, sendQuery, signal) {
  let task = result(value, true)?.createGenerationTask;
  const id = task?.id;
  if (!validId(id)) fail('submission_unknown');

  // Only queries are replayable. Never re-enter the paid mutation on a timeout.
  async function read(query, id) {
    for (let attempt = 0; ; attempt++) {
      checkAbort(signal);
      try {
        return result(await sendQuery({ query, variables: { id } }), false);
      } catch (error) {
        if (attempt >= 3 || !['network', 'timeout', 'rate_limit'].includes(error?.code)) throw error;
        await delay(500 * 2 ** attempt, undefined, { signal });
      }
    }
  }

  // The media engine also bounds the entire operation by its image deadline.
  for (let poll = 0; task.status !== 'completed'; poll++) {
    if (task.status === 'failed') fail('generation_failed');
    if (['cancelled', 'canceled'].includes(task.status)) fail('cancelled');
    if (!task.status || poll >= 90) fail('remote_may_continue');
    try {
      if (poll) await delay(2000, undefined, { signal });
      task = (await read(taskQuery, id))?.task;
      if (task?.id !== id) fail('response');
    } catch {
      fail('remote_may_continue');
    }
  }
  const outputs = task.outputs?.batch ?? [task.outputs];
  if (!Array.isArray(outputs) || outputs.length !== count ||
      outputs.some(item => !validId(item?.mediaId)) ||
      new Set(outputs.map(item => item.mediaId)).size !== count) fail('response');
  const images = [];
  for (const { mediaId } of outputs) {
    const media = (await read(mediaQuery, mediaId))?.media;
    if (media?.id !== mediaId || !Array.isArray(media.urls)) fail('response');
    const url = media.urls.find(item => item?.variant === 'PUBLIC')?.url;
    if (typeof url !== 'string' || !url.startsWith('https://')) fail('response');
    images.push({ url });
  }
  return { images };
}
