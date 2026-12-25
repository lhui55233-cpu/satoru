// sendFile / attachFile effect: validation and bridge staging of path/content.
//   node --test runtime/tests/native-send-file.test.mjs
import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { AttachmentRuntime } from "../bridge/dsh-go-bridge/lib/native/attachment-runtime.js";
import { normalize as normalizeEffects } from "../bridge/dsh-go-bridge/lib/native/effects.js";
import { LIMITS } from "../bridge/dsh-go-bridge/lib/native/limits.js";

const panels = new Set(["main"]);
const caps = { declared: ["attach"], features: ["attach", "send-file"] };
const norm = (effect, opts = {}) =>
  normalizeEffects(effect, { panels, capabilities: caps, userGesture: true, ...opts });

test("sendFile accepts path, content, bodyBase64 and stage src; attachFile is an alias", () => {
  assert.deepEqual(norm({ type: "sendFile", path: "/tmp/262题.md" }).effects,
    [{ type: "sendFile", path: "/tmp/262题.md", name: "262题.md" }]);
  assert.deepEqual(norm({ type: "attachFile", name: "a.md", content: "hello", text: "试卷" }).effects,
    [{ type: "sendFile", content: "hello", name: "a.md", text: "试卷" }]);
  assert.equal(norm({ sendFile: { name: "a.bin", bodyBase64: "aGk=" } }).effects[0].type, "sendFile");
  const tok = "A".repeat(32);
  assert.equal(norm({ type: "sendFile", src: `stage:${tok}`, name: "a.txt" }).effects[0].src, `stage:${tok}`);
});

test("sendFile rejects missing capability, no gesture, two sources and oversize content", () => {
  assert.equal(norm({ type: "sendFile", path: "/tmp/a" },
    { capabilities: { declared: [], features: ["send-file"] } }).violation, false);
  assert.equal(norm({ type: "sendFile", path: "/tmp/a" },
    { capabilities: { declared: ["attach"], features: ["attach"] } }).effects.length, 0);
  assert.equal(norm({ type: "sendFile", path: "/tmp/a" }, { userGesture: false }).violation, true);
  assert.equal(norm({ type: "sendFile", path: "/tmp/a", content: "x" }).violation, true);
  assert.equal(norm({ type: "sendFile", name: "a" }).violation, true);
  assert.equal(norm({ type: "sendFile", name: "a", content: "x".repeat(LIMITS.attachmentBytes + 1) }).violation, true);
  assert.equal(norm({ type: "sendFile", path: "/tmp/a" }, { static: true }).violation, true);
});

test("bind stages path and content into single-use stage tokens with bytes", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "dsh-send-file-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, "262题.md");
  writeFileSync(file, "# 试卷\n");
  const rec = { pkg: "p", uid: 1, stamp: 1, parsed: { capabilities: ["attach"], assetsDir: undefined } };
  const core = {
    limits: LIMITS,
    plugin: () => rec,
    stateOf: () => "ok",
    onChanged: () => () => {},
  };
  const runtime = new AttachmentRuntime(core, { fail: (s, c, m) => { throw new Error(m); } });
  t.after(() => runtime.dispose());
  const conn = { id: "c1", helloed: true, ws: { closed: false }, features: ["attach", "send-file"] };
  const issues = [];
  const effects = runtime.bind([
    { type: "sendFile", path: file, name: "262题.md" },
    { type: "sendFile", content: "hello", name: "a.txt", mediaType: "text/plain" },
    { type: "sendFile", path: join(dir, "missing.md"), name: "missing.md" },
  ], rec, conn, issues);
  assert.equal(effects.length, 2);
  assert.match(effects[0].src, /^stage:[A-Za-z0-9_-]{32}$/);
  assert.equal(effects[0].path, undefined);
  assert.ok(effects[0].bytes > 0);
  assert.match(effects[1].src, /^stage:/);
  assert.equal(effects[1].bytes, 5);
  assert.equal(issues.length, 1);
});
