// Talks to a running board app (demo data) the way Claude does. Usage: node smoke.mjs <code>
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";

const server = fileURLToPath(new URL("../server/index.js", import.meta.url));

function connect(code) {
  const child = spawn(process.execPath, [server], { env: { ...process.env, BOARD_CODE: code, BOARD_NO_OPEN: "1" }, stdio: ["pipe", "pipe", "inherit"] });
  const waiting = new Map();
  let next = 1;
  createInterface({ input: child.stdout }).on("line", (line) => {
    const message = JSON.parse(line);
    waiting.get(message.id)?.(message);
  });
  const request = (method, params) => new Promise((resolve) => {
    const id = next++;
    waiting.set(id, resolve);
    child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  });
  const raw = async (name, args = {}) => (await request("tools/call", { name, arguments: args })).result;
  const tool = async (name, args) => {
    const result = await raw(name, args);
    assert(!result.isError, `${name}: ${result.content[0].text}`);
    return JSON.parse(result.content[0].text);
  };
  return { request, raw, tool, close: () => child.kill() };
}

const claude = connect(process.argv[2]);
const hello = await claude.request("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } });
assert.equal(hello.result.protocolVersion, "2025-06-18");
const { tools } = (await claude.request("tools/list")).result;
assert(tools.length > 10);

// The app may still be starting.
let first;
for (let i = 0; i < 60; i++) {
  first = await claude.raw("list_boards");
  if (!first.isError) break;
  await new Promise((resolve) => setTimeout(resolve, 1000));
}
const { boards, affiliations } = await claude.tool("list_boards");
const moving = boards.find((board) => board.path === "Projects › 이사 준비");
assert(moving, "demo board");

const task = await claude.tool("create_item", { kind: "task", title: "연결 확인 ✅", board_id: moving.id, date: "2030-01-02", time: "15:30", note: "긴 메모" });
assert.deepEqual([task.date, task.time, task.done], ["2030-01-02", "15:30", false]);
const found = await claude.tool("list_tasks", { due_from: "2030-01-02", due_to: "2030-01-02" });
assert.deepEqual(found.tasks.map((item) => item.id), [task.id]);
const { cards } = await claude.tool("get_board", { id: task.id });
await claude.tool("edit_card", { id: cards[0].id, append: "가".repeat(100_000) }); // Longer than one network packet.
assert.equal((await claude.tool("get_card", { id: cards[0].id })).length, 100_005);
assert.equal((await claude.tool("complete_task", { id: task.id })).done, true);
const refused = await claude.raw("create_item", { kind: "board", title: "소속 없음", area: "projects" });
assert(refused.isError && refused.content[0].text.includes(affiliations[0]));
claude.close();

const stranger = connect("wrong");
const wrong = await stranger.raw("list_boards");
assert(wrong.isError && wrong.content[0].text.includes("code is wrong"));
stranger.close();

const url = "http://127.0.0.1:47825/call";
const options = { method: "POST", headers: { Authorization: `Bearer ${process.argv[2]}`, Origin: "https://example.com" }, body: "{}" };
assert.equal((await fetch(url, options)).status, 403, "a web page is refused");
console.log("connector OK");
process.exit(0);
