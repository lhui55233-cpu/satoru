// Deleted single messages: engine log is append-only, so the shell registers
// the deleted text here and satoru-context filters it out of every LLM
// request for that session. Registry lives beside other engine state.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

export const deletedMessagesPath = () =>
  process.env.SATORU_DELETED_MESSAGES || join(homedir(), ".dsh", "satoru-deleted-messages.json");

export function readDeletedMessages(path = deletedMessagesPath()) {
  try {
    const data = JSON.parse(readFileSync(path, "utf8"));
    return data && typeof data === "object" && !Array.isArray(data) ? data : {};
  } catch { return {}; }
}

export function updateDeletedMessages({ sessionId, text, remove }, path = deletedMessagesPath()) {
  const data = readDeletedMessages(path);
  const list = Array.isArray(data[sessionId]) ? data[sessionId] : [];
  data[sessionId] = remove ? list.filter((t) => t !== text) : [...new Set([...list, text])];
  if (!data[sessionId].length) delete data[sessionId];
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, JSON.stringify(data));
  return data[sessionId]?.length ?? 0;
}

export function createDeletedMessages({ readBody, send }) {
  return {
    async handle(req, res, path) {
      if (path !== "/dsh-go/v1/deleted-messages") return false;
      if (req.method !== "POST") { req.resume(); send(res, 405, { error: { code: "method-not-allowed" } }); return true; }
      try {
        const body = JSON.parse((await readBody(req, 262144)).toString("utf8"));
        if (typeof body?.sessionId !== "string" || !body.sessionId || typeof body?.text !== "string" || !body.text)
          throw new Error("bad");
        const count = updateDeletedMessages(body);
        send(res, 200, { ok: true, count });
      } catch { send(res, 400, { error: { code: "bad-request" } }); }
      return true;
    },
  };
}
