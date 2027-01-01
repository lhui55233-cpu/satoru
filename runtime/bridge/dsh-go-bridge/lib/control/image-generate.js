// image_generate:AI 主动生图,走用户在「图像与视频」设置里选的服务
// (媒体插件命名空间的 services/defaults,含自定义 API)。生成要花钱,
// 每次先弹授权卡写清提示词与服务/模型;没配服务或密钥明说去设置配,
// 不编造出图。图落盘到会话工作区 generated/,结果带路径,壳按工具图
// 卡摞/长图折叠同源回显。视频不做(无可用协议证据)。
//
// PixAI 复用媒体插件的 generate_image，由它统一处理凭据、费用确认、
// 预算及下载。OpenAI 兼容的自定义 API 仍使用原有 images/generations。
import { mkdirSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export const IMAGE_PROFILES = ['openai-compatible', 'openai-gpt-image', 'pixai-image'];
const MEDIA_PLUGIN_NAMES = ['@dsh-go/media', '@ccch1mneyyy/dsh-media', 'dsh-media'];
const ASPECT_SIZE = {
  '1:1': '1024x1024',
  '3:4': '1024x1365',
  '4:3': '1365x1024',
  '9:16': '1024x1820',
  '16:9': '1820x1024',
  '2:3': '1024x1536',
  '3:2': '1536x1024',
};

const str = (v, max = 4096) => (typeof v === 'string' && v.trim() !== '' && v.length <= max ? v.trim() : undefined);

/** 媒体插件的有效配置:loader 条目里找媒体插件,读 fiber.effectiveConfig。 */
export function mediaConfigOf(ctx) {
  try {
    for (const entry of ctx.get('loader')?.entries?.() ?? []) {
      const name = entry?.options?.name;
      if (typeof name !== 'string') continue;
      if (!MEDIA_PLUGIN_NAMES.includes(name) && !name.endsWith('/dsh-media')) continue;
      const fiber = entry.fiber;
      const config = fiber && 'effectiveConfig' in fiber ? fiber.effectiveConfig : fiber?.config;
      if (config && typeof config === 'object') return config;
    }
  } catch {}
  return null;
}

function readSetting(ref) {
  return typeof ref?.get === 'function' ? ref.get() : ref?.value ?? ref;
}

function servicesOf(config) {
  const root = readSetting(config);
  const services = readSetting(root?.services);
  return {
    defaults: readSetting(root?.defaults) ?? {},
    services: Array.isArray(services) ? services.filter(s => s && typeof s === 'object') : [],
  };
}

function modelsOf(service) {
  const raw = service.models;
  const list = Array.isArray(raw) ? raw : typeof raw === 'string' ? raw.split(',') : [];
  return list.map((m) => (typeof m === 'string' ? m.trim() : '')).filter(Boolean);
}

/**
 * 选服务与模型:args.service/model 指定优先,其次设置里的图片默认,
 * 再第一个启用的可用图片服务。选不到抛给人看的错。
 */
export function pickImageService(config, args = {}) {
  const { defaults, services } = servicesOf(config);
  if (!services.length) {
    throw new Error('还没配图片生成服务:去设置「图像与视频」添加服务并填密钥,再让我生成');
  }
  const explicitService = str(args.service, 128);
  const explicitModel = str(args.model, 256);
  if ((args.service != null && !explicitService) || (args.model != null && !explicitModel)) {
    throw new Error('请检查图片服务和模型名称');
  }
  const wantedService = explicitService ?? str(defaults.imageServiceId, 128) ?? str(defaults.serviceId, 128);
  const defaultModel = str(defaults.imageModelId, 256) ?? str(defaults.modelId, 256);
  let unsupported = null;
  for (const service of services) {
    // Never silently charge another service when the selected one is disabled.
    if (service.enabled !== true || (wantedService && service.id !== wantedService)) continue;
    const models = modelsOf(service);
    if (!models.length || (explicitModel && !models.includes(explicitModel))) continue;
    if (!IMAGE_PROFILES.includes(service.profile)) {
      unsupported ??= service;
      continue;
    }
    const model = explicitModel ?? (models.includes(defaultModel) ? defaultModel : models[0]);
    return { service, model };
  }
  if (unsupported) {
    throw new Error(
      `当前图片服务「${unsupported.label || unsupported.id}」的协议 ${unsupported.profile} 还不支持 AI 直接调用;` +
        '请用生成模式出图,或在设置「图像与视频」加一个 OpenAI 兼容的自定义 API',
    );
  }
  throw new Error('图片服务没启用或没选模型:去设置「图像与视频」检查后再让我生成');
}

/** images/generations 请求体;size 只在给了比例时带。 */
export function imageRequestBody({ model, prompt, count, aspect, responseFormat }) {
  return {
    model,
    prompt,
    n: count,
    ...(ASPECT_SIZE[aspect] ? { size: ASPECT_SIZE[aspect] } : {}),
    ...(responseFormat === 'url' || responseFormat === 'b64_json' ? { response_format: responseFormat } : {}),
  };
}

function extOf(bytes) {
  if (bytes[0] === 0x89 && bytes[1] === 0x50) return 'png';
  if (bytes[0] === 0xff && bytes[1] === 0xd8) return 'jpg';
  if (bytes.toString('ascii', 0, 4) === 'RIFF') return 'webp';
  return 'png';
}

/**
 * 真生成:调服务、落盘、返回 {paths, service, model}。
 * fetchImpl/env/now 可注入给测试;密钥只进请求头,不进结果与日志。
 */
export async function generateImages(args, { config, env = process.env, fetchImpl = fetch, cwd, now = Date.now, mediaTool, exec } = {}) {
  const prompt = str(args?.prompt, 4000);
  if (!prompt) throw new Error('image_generate 需要 prompt(画面描述)');
  const count = Math.min(4, Math.max(1, Math.round(Number(args?.count) || 1)));
  const aspect = str(args?.aspect, 16);
  const { service, model } = pickImageService(config, args ?? {});
  if (service.profile === 'pixai-image') {
    if (!mediaTool?.execute) throw new Error('请启用新版图像与视频插件，并在设置「图像与视频」配置 PixAI 密钥');
    const result = await mediaTool.execute({
      serviceId: service.id, modelId: model, prompt, n: count, ...(aspect ? { aspect } : {}),
    }, exec);
    const paths = result?.meta?.items?.map(item => item.path);
    if (result?.meta?.status !== 'done' || paths?.length !== count || paths.some(path => !path)) {
      throw new Error('PixAI 未返回完整图片，请先核对服务端记录，避免重复扣费');
    }
    return { paths, service: service.label || service.id, model, prompt };
  }
  const baseUrl = str(service.baseUrl, 2048)?.replace(/\/+$/, '');
  if (!baseUrl || !/^https?:\/\//.test(baseUrl)) {
    throw new Error(`图片服务「${service.label || service.id}」的地址不对:去设置「图像与视频」检查`);
  }
  const keyRef = str(service.keyRef, 128);
  const key = keyRef ? env[keyRef] : undefined;
  if (!key) {
    throw new Error(`图片服务「${service.label || service.id}」还没配密钥:去设置「图像与视频」填好密钥再让我生成`);
  }
  const response = await fetchImpl(`${baseUrl}/images/generations`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` },
    body: JSON.stringify(imageRequestBody({ model, prompt, count, aspect, responseFormat: service.responseFormat })),
    signal: AbortSignal.timeout(180000),
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok) {
    const detail = payload?.error?.message ?? payload?.message ?? `HTTP ${response.status}`;
    throw new Error(`图片生成失败(${service.label || service.id} / ${model}):${String(detail).slice(0, 300)}`);
  }
  const items = Array.isArray(payload?.data) ? payload.data : [];
  if (!items.length) throw new Error('图片服务没返回图片,换个描述或稍后再试');
  const dir = join(cwd || homedir(), 'generated');
  mkdirSync(dir, { recursive: true });
  const paths = [];
  for (const [index, item] of items.entries()) {
    let bytes;
    if (typeof item?.b64_json === 'string' && item.b64_json) {
      bytes = Buffer.from(item.b64_json, 'base64');
    } else if (typeof item?.url === 'string' && /^https?:\/\//.test(item.url)) {
      const got = await fetchImpl(item.url, { signal: AbortSignal.timeout(60000) });
      if (!got.ok) throw new Error(`生成图下载失败:HTTP ${got.status}`);
      bytes = Buffer.from(await got.arrayBuffer());
    } else {
      continue;
    }
    if (!bytes.length || bytes.length > 32 * 1024 * 1024) continue;
    const path = join(dir, `image-${now()}-${index + 1}.${extOf(bytes)}`);
    writeFileSync(path, bytes);
    paths.push(path);
  }
  if (!paths.length) throw new Error('图片服务返回的内容读不懂,没有可用的图');
  return { paths, service: service.label || service.id, model, prompt };
}

const DESCRIPTION = [
  'Generate images with the image service the user configured in Settings (图像与视频),',
  'including PixAI and custom OpenAI-compatible APIs. By default, ask for authorization',
  'with the prompt, service and model because generation costs money. The images are',
  'saved under generated/ in the workspace and shown in the conversation. If no service',
  'or key is configured the call fails and says so — tell the user to configure it in',
  'Settings instead of retrying. Never resubmit an uncertain paid request automatically.',
  'Video is not supported by this tool.',
].join(' ');

/** 与 dsh_control 同一注册缝:普通会话才有,子代理/伙伴会话不注册。 */
export function mountImageGenerate(ctx, { skips = () => false, generate = generateImages } = {}) {
  ctx.on('agent/created', ({ agent }) => {
    if (agent.session.header.origin === 'subagent' || skips(agent)) return;
    agent.ctx.plugin({
      name: 'satoru-image-generate',
      inject: ['tools'],
      apply(scope) {
        scope.tools.register({
          name: 'image_generate',
          host: 'independent',
          description: DESCRIPTION,
          parameters: {
            type: 'object',
            properties: {
              prompt: { type: 'string', description: '画面描述' },
              count: { type: 'integer', description: '张数 1-4,默认 1' },
              aspect: { type: 'string', description: '比例,如 1:1 / 3:4 / 16:9' },
              service: { type: 'string', description: '服务 id,不填用设置里的默认' },
              model: { type: 'string', description: '模型 id,不填用设置里的默认' },
            },
            required: ['prompt'],
          },
          output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
          isConcurrencySafe: () => false,
          async execute(args, exec) {
            const prompt = str(args?.prompt, 4000);
            if (!prompt) throw new Error('image_generate 需要 prompt(画面描述)');
            const config = mediaConfigOf(ctx);
            // 先选服务再弹卡:没配好直接明说,不让她白点一次授权。
            const { service, model } = pickImageService(config, args ?? {});
            // Never re-read volatile settings after asking for a particular model.
            const selected = { services: [{ ...service }], defaults: { imageModelId: model } };
            if (service.profile === 'pixai-image') {
              // Use the same session/abort signal and approval call ID as the outer tool.
              const mediaTool = scope.tools.get('generate_image', exec.agent);
              const result = await generate(args, { config: selected, mediaTool, exec });
              return JSON.stringify({ ...result, note: '图片已显示在对话里,回复时不用再贴路径' });
            }
            const summary = `生成图片:${prompt.slice(0, 80)}(${service.label || service.id} / ${model},会产生费用)`;
            const decision = await ctx.waterfall('approval/request', {
              agent: exec.agent,
              toolName: 'image_generate',
              callId: exec.callId,
              reason: summary,
              displayReason: { en: summary, zh: summary },
              signal: exec.signal,
            }, () => Promise.resolve('unavailable'));
            if (decision !== 'allowed-once') throw new Error('用户没有授权,没生成图片');
            const result = await generate(args, { config: selected, cwd: agent.session.header.cwd });
            return JSON.stringify({ ...result, note: '图片已显示在对话里,回复时不用再贴路径' });
          },
        });
      },
    });
  });
}
