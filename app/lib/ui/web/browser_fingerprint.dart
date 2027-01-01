// Per-environment browser fingerprint for the built-in browser: each
// named account (browser_accounts.dart) gets a stable persona derived
// from its id, so stacked accounts do not present the identical device
// to sites. The default account (unnamed) keeps the real fingerprint.
//
// What this can and cannot do on Android WebView, honestly:
// - UA is set natively before load, so the HTTP header matches JS.
// - The rest is JS injection on page start/finish. Page scripts that
//   run before injection still see real values; there is no
//   document-start hook in webview_flutter. Canvas/WebGL noise only
//   covers the common readback paths, and IP / TLS / WebRTC / font
//   list / sensor fingerprints are untouched. This separates casual
//   same-device correlation between environments; it is not a
//   fingerprint-browser kernel (BotBrowser class) and must not be
//   sold as one.
// Personas stay coherent and mild (same UTC+8 zone family, plausible
// Android models) so sites do not break or flag obvious mismatches.

import 'dart:convert';

import 'browser_accounts.dart';

class BrowserFingerprint {
  const BrowserFingerprint({
    required this.seed,
    required this.userAgent,
    required this.language,
    required this.timezone,
    required this.hardwareConcurrency,
    required this.deviceMemory,
    required this.screenWidth,
    required this.screenHeight,
    required this.devicePixelRatio,
    required this.webglVendor,
    required this.webglRenderer,
  });

  final int seed;
  final String userAgent;
  final String language;
  final String timezone;
  final int hardwareConcurrency;
  final int deviceMemory;
  final int screenWidth;
  final int screenHeight;
  final double devicePixelRatio;
  final String webglVendor;
  final String webglRenderer;

  /// Null for the default account: it keeps the real fingerprint.
  static BrowserFingerprint? forAccount(BrowserAccount account) {
    if (account.name.trim().isEmpty || account.id == 'default') return null;
    final seed = _fnv1a(account.id);
    final persona = _personas[seed % _personas.length];
    final chrome = 126 + (seed >> 8) % 6;
    return BrowserFingerprint(
      seed: seed,
      userAgent:
          'Mozilla/5.0 (Linux; Android ${persona.android}; ${persona.model}) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$chrome.0.0.0 '
          'Mobile Safari/537.36',
      language: _pick(seed, 4, const ['zh-CN', 'zh-CN', 'zh-Hans-CN', 'zh-CN']),
      timezone: _pick(seed, 6, const ['Asia/Shanghai', 'Asia/Shanghai', 'Asia/Hong_Kong', 'Asia/Taipei']),
      hardwareConcurrency: _pick(seed, 10, const [8, 8, 6, 10]),
      deviceMemory: _pick(seed, 12, const [8, 8, 12, 6]),
      screenWidth: persona.width,
      screenHeight: persona.height,
      devicePixelRatio: persona.dpr,
      webglVendor: persona.vendor,
      webglRenderer: persona.renderer,
    );
  }

  static T _pick<T>(int seed, int shift, List<T> options) => options[(seed >> shift) % options.length];

  static int _fnv1a(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  /// Injection script; idempotent per page. Values are JSON-encoded,
  /// never interpolated raw.
  String get script {
    final config = jsonEncode({
      'seed': seed,
      'language': language,
      'timezone': timezone,
      'cores': hardwareConcurrency,
      'memory': deviceMemory,
      'width': screenWidth,
      'height': screenHeight,
      'dpr': devicePixelRatio,
      'vendor': webglVendor,
      'renderer': webglRenderer,
    });
    return '''
(() => {
  if (window.__satoruFp) return;
  window.__satoruFp = true;
  const c = $config;
  const def = (obj, key, value) => {
    try { Object.defineProperty(obj, key, { get: () => value, configurable: true }); } catch (e) {}
  };
  def(Navigator.prototype, 'language', c.language);
  def(Navigator.prototype, 'languages', Object.freeze([c.language, 'zh', 'en']));
  def(Navigator.prototype, 'hardwareConcurrency', c.cores);
  def(Navigator.prototype, 'deviceMemory', c.memory);
  def(Navigator.prototype, 'platform', 'Linux armv8l');
  def(Navigator.prototype, 'maxTouchPoints', 5);
  def(Screen.prototype, 'width', c.width);
  def(Screen.prototype, 'height', c.height);
  def(Screen.prototype, 'availWidth', c.width);
  def(Screen.prototype, 'availHeight', c.height);
  def(Screen.prototype, 'colorDepth', 24);
  def(window, 'devicePixelRatio', c.dpr);
  try {
    const orig = Intl.DateTimeFormat.prototype.resolvedOptions;
    Intl.DateTimeFormat.prototype.resolvedOptions = function () {
      const r = orig.call(this);
      r.timeZone = c.timezone;
      r.locale = c.language;
      return r;
    };
  } catch (e) {}
  // Seeded ±1 noise on canvas readback: stable within the environment,
  // different across environments, invisible in normal rendering.
  let state = c.seed || 1;
  const rand = () => (state = (state * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
  const noise = (data) => {
    for (let i = 0; i < data.length; i += 4096) {
      const j = i + Math.floor(rand() * 1024) * 4;
      if (j < data.length) data[j] = Math.max(0, Math.min(255, data[j] + (rand() > 0.5 ? 1 : -1)));
    }
  };
  try {
    const origGet = CanvasRenderingContext2D.prototype.getImageData;
    CanvasRenderingContext2D.prototype.getImageData = function (...args) {
      const img = origGet.apply(this, args);
      noise(img.data);
      return img;
    };
    const origUrl = HTMLCanvasElement.prototype.toDataURL;
    HTMLCanvasElement.prototype.toDataURL = function (...args) {
      try {
        const ctx = this.getContext('2d');
        if (ctx && this.width && this.height) {
          const img = origGet.call(ctx, 0, 0, this.width, this.height);
          noise(img.data);
          ctx.putImageData(img, 0, 0);
        }
      } catch (e) {}
      return origUrl.apply(this, args);
    };
  } catch (e) {}
  try {
    const patchGl = (proto) => {
      if (!proto) return;
      const origParam = proto.getParameter;
      proto.getParameter = function (p) {
        if (p === 37445) return c.vendor;
        if (p === 37446) return c.renderer;
        return origParam.call(this, p);
      };
    };
    patchGl(window.WebGLRenderingContext && WebGLRenderingContext.prototype);
    patchGl(window.WebGL2RenderingContext && WebGL2RenderingContext.prototype);
  } catch (e) {}
})();
''';
  }
}

class _Persona {
  const _Persona(this.model, this.android, this.width, this.height, this.dpr, this.vendor, this.renderer);
  final String model;
  final int android;
  final int width;
  final int height;
  final double dpr;
  final String vendor;
  final String renderer;
}

const _personas = <_Persona>[
  _Persona('Pixel 8', 14, 412, 915, 2.625, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G715, OpenGL ES 3.2)'),
  _Persona(
    'SM-S928B',
    14,
    412,
    915,
    2.625,
    'Google Inc. (Qualcomm)',
    'ANGLE (Qualcomm, Adreno (TM) 750, OpenGL ES 3.2)',
  ),
  _Persona(
    '23127PN0CC',
    14,
    393,
    873,
    2.75,
    'Google Inc. (Qualcomm)',
    'ANGLE (Qualcomm, Adreno (TM) 740, OpenGL ES 3.2)',
  ),
  _Persona('CPH2581', 14, 412, 919, 2.625, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G720, OpenGL ES 3.2)'),
  _Persona('V2307A', 14, 384, 854, 2.75, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G615, OpenGL ES 3.2)'),
  _Persona('Pixel 7a', 14, 412, 892, 2.625, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G710, OpenGL ES 3.2)'),
  _Persona('SM-A556B', 14, 384, 854, 2.75, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G68, OpenGL ES 3.2)'),
  _Persona('2311DRK48C', 14, 393, 873, 2.75, 'Google Inc. (ARM)', 'ANGLE (ARM, Mali-G715, OpenGL ES 3.2)'),
];
