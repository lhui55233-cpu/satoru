// image_generate:选设置里的服务/模型、没配明说、生成落盘、密钥不进结果。
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { generateImages, imageRequestBody, pickImageService } from '../bridge/dsh-go-bridge/lib/control/image-generate.js';

const config = {
  services: [
    { id: 'ark', label: '火山', enabled: true, provider: 'ark', baseUrl: 'https://ark.example', profile: 'ark-image', models: 'seedream', keyRef: 'ARK_KEY' },
    { id: 'custom', label: '我的API', enabled: true, provider: 'custom', baseUrl: 'https://api.example/v1/', profile: 'openai-compatible', responseFormat: 'b64_json', models: ['img-1', 'img-2'], keyRef: 'CUSTOM_KEY' },
  ],
  defaults: { imageServiceId: 'custom', imageModelId: 'img-2' },
};

test('按设置默认选服务与模型,指定优先', () => {
  const picked = pickImageService(config, {});
  assert.equal(picked.service.id, 'custom');
  assert.equal(picked.model, 'img-2');
  assert.equal(pickImageService(config, { model: 'img-1' }).model, 'img-1');
});

test('没配服务/协议不支持明说', () => {
  assert.throws(() => pickImageService(null, {}), /去设置「图像与视频」/);
  assert.throws(() => pickImageService({ services: [config.services[0]] }, {}), /不支持 AI 直接调用/);
});

test('请求体带比例尺寸与 response_format', () => {
  assert.deepEqual(
    imageRequestBody({ model: 'm', prompt: '猫', count: 2, aspect: '3:4', responseFormat: 'b64_json' }),
    { model: 'm', prompt: '猫', n: 2, size: '1024x1365', response_format: 'b64_json' },
  );
  assert.deepEqual(imageRequestBody({ model: 'm', prompt: '猫', count: 1 }), { model: 'm', prompt: '猫', n: 1 });
});

test('生成落盘,密钥只进请求头', async () => {
  const cwd = mkdtempSync(join(tmpdir(), 'satoru-img-'));
  const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
  let seen;
  const fetchImpl = async (url, init) => {
    seen = { url, init };
    return { ok: true, json: async () => ({ data: [{ b64_json: png.toString('base64') }] }) };
  };
  const result = await generateImages(
    { prompt: '窗台上的橘猫', aspect: '1:1' },
    { config, env: { CUSTOM_KEY: 'sk-test-secret' }, fetchImpl, cwd, now: () => 123 },
  );
  assert.equal(seen.url, 'https://api.example/v1/images/generations');
  assert.equal(seen.init.headers.authorization, 'Bearer sk-test-secret');
  assert.equal(result.paths.length, 1);
  assert.ok(existsSync(result.paths[0]));
  assert.deepEqual(readFileSync(result.paths[0]), png);
  assert.ok(!JSON.stringify(result).includes('sk-test-secret'));
});

test('没配密钥明说去设置,不发请求', async () => {
  let called = false;
  await assert.rejects(
    () => generateImages({ prompt: '猫' }, { config, env: {}, fetchImpl: async () => { called = true; }, cwd: tmpdir() }),
    /还没配密钥.*设置「图像与视频」/,
  );
  assert.equal(called, false);
});

test('服务报错带原因,不编造', async () => {
  const fetchImpl = async () => ({ ok: false, status: 401, json: async () => ({ error: { message: 'invalid key' } }) });
  await assert.rejects(
    () => generateImages({ prompt: '猫' }, { config, env: { CUSTOM_KEY: 'x' }, fetchImpl, cwd: tmpdir() }),
    /生成失败.*invalid key/,
  );
});
