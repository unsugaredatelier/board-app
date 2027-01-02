import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { app, newKey, openPage, rpc, signIn, startServer, submit, token, tool } from "./helpers.mjs";

let server, base;
const key = newKey();
before(async () => { server = await startServer(8791); base = server.base; });
after(() => server?.stop());

const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`.toUpperCase();
const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Seoul" }).format(Date.now());
const shift = (days) => new Date(Date.parse(today) + days * 86400_000).toISOString().slice(0, 10);

const info = { id: "info", type: "info", updated: 0, data: {
  time_zone: "Asia/Seoul", affiliations: ["가게", "개인"], window: [shift(-365), shift(730)],
  areas: [{ id: "inbox", name: "수집함", hidden: false }, { id: "projects", name: "Projects", hidden: false }, { id: "archives", name: "Archives", hidden: true }],
} };
const board = (n, title, more = {}) => ({ id: id(n), type: "board", parent: null, updated: 100, ...more,
  data: { out: { kind: "board", title, ...more.out }, sort: n, created: n, ...more.data }, search: more.search ?? title.toLowerCase() });
const card = (n, parent, text, more = {}) => ({ id: id(n), type: "card", parent: id(parent), updated: 100,
  data: { out: { kind: "document", ...more.out }, at: more.at ?? [0, n, n] }, body: text, search: text.toLowerCase() });

const long = "가".repeat(25_000) + "\nKey는 서랍에";
const records = [
  info,
  board(1, "이사 준비", { data: { area: "projects", affiliations: ["가게"] }, out: { has_contents: true }, extra: { links: [id(4)] } }),
  board(2, "견적 받기", { parent: id(1), out: { kind: "task", done: false, date: shift(-1) }, data: { due: Date.parse(shift(-1)), affiliations: ["가게"] } }),
  board(3, "회의", { parent: id(1), out: { kind: "event", date: shift(-7), end_date: shift(-7), time: "10:00", end_time: "11:00", repeat: "weekly" },
    extra: { spans: [[shift(0), shift(0), "10:00", shift(0), "11:00"], [shift(7), shift(7), "10:00", shift(7), "11:00"]] } }),
  board(4, "지난 일", { data: { area: "archives" }, extra: { handwriting: "손글씨 우유" }, search: "지난 일\n손글씨 우유" }),
  card(10, 1, long, { at: [5, 0, 1] }),
  card(11, 1, "100% 확인_필요", { out: { kind: "sticky" }, at: [1, 0, 2] }),
  { id: id(12), type: "arrow", parent: id(1), updated: 100, data: { out: { from: id(2), to: id(3) }, at: [0, 0, 0] } },
];
let state;
const push = (device, body) => app(base, key, "push", { epoch: state.epoch, rev: state.rev, device, ...body });

test("only the first key owns the server", async () => {
  assert.equal((await app(base, newKey(), "state")).on, false);
  assert.equal((await app(base, newKey(), "pair")).status, 401);
  state = await app(base, key, "on");
  assert.equal(state.on, true);
  for (const action of ["state", "on", "off", "push", "pair"]) assert.equal((await app(base, newKey(), action)).status, 403);
  assert.equal((await app(base, "short", "state")).status, 401);
});

test("signing in needs the code from the app", async () => {
  assert.equal((await rpc(base, "nonsense", "tools/list")).status, 401);
  let page = await openPage(base);
  assert.equal(page.status, 200);
  assert.ok(!page.html.includes("<b>"), "the client's name is escaped");
  page = await submit(page, "12345678");
  assert.match(page.html, /쓸 수 있는 코드가 없어요/);
  const { code } = await app(base, key, "pair");
  const wrong = code === "00000000" ? "11111111" : "00000000";
  for (let i = 0; i < 5; i++) {
    page = await submit(page, wrong);
    assert.match(page.html, /코드가 맞지 않아요/);
  }
  page = await submit(page, code);
  assert.match(page.html, /쓸 수 있는 코드가 없어요/, "five wrong tries end the code");
  const other = await openPage(base, "https://example.com/callback");
  assert.match(other.html, /클로드에서 온 요청만/);
  const denied = await submit(await openPage(base), "", "deny");
  assert.match(denied.location, /error=access_denied/);
});

test("reads the copy", async () => {
  const { page, tokens } = await signIn(base, key);
  const access = tokens.access_token;
  const ask = (name, args) => tool(base, access, name, args);
  await assert.rejects(ask("list_boards"), /not ready yet/);
  assert.equal((await push("mac", { put: records, complete: true })).status, 200);

  const names = (await rpc(base, access, "tools/list")).body.result.tools.map((each) => each.name);
  assert.deepEqual(names, ["list_boards", "get_board", "get_card", "search", "list_tasks", "list_events"]);

  const boards = await ask("list_boards");
  assert.deepEqual(boards.boards, [{ id: id(1), path: "Projects › 이사 준비", affiliations: ["가게"], open_tasks: 1 }]);
  assert.ok(boards.now.startsWith(today) && boards.as_of.startsWith(today));
  assert.equal((await ask("list_boards", { area: "archives" })).boards[0].path, "Archives › 지난 일");

  const moving = await ask("get_board", { id: id(1).toLowerCase() });
  assert.deepEqual(moving.cards.map((each) => each.id), [id(11), id(10)]);
  assert.equal(moving.cards[1].text.length, 4000);
  assert.ok(moving.cards[1].truncated);
  assert.deepEqual(moving.arrows, [{ from: id(2), to: id(3) }]);
  assert.deepEqual(moving.children.map((each) => each.title), ["견적 받기", "회의"]);
  assert.deepEqual(moving.linked_from, [{ id: id(4), path: "Archives › 지난 일" }]);

  const first = await ask("get_card", { id: id(10) });
  assert.equal(first.next_offset, 20_000);
  const second = await ask("get_card", { id: id(10), offset: first.next_offset });
  assert.equal(first.text + second.text, long);
  assert.equal(second.next_offset, undefined);

  const found = await ask("search", { query: "KEY는" });
  assert.equal(found.cards[0].id, id(10));
  assert.match(found.cards[0].excerpt, /^…가+ Key는 서랍에$/);
  assert.equal((await ask("search", { query: "0% 확인_" })).cards.length, 1);
  assert.match((await ask("search", { query: "우유" })).boards[0].handwriting, /^손글씨 우유$/);

  const tasks = (await ask("list_tasks", { due_to: shift(-1) })).tasks;
  assert.deepEqual(tasks.map((each) => [each.title, each.overdue, each.path]), [["견적 받기", true, "Projects › 이사 준비 › 견적 받기"]]);
  assert.equal((await ask("list_tasks", { due_from: today })).tasks.length, 0);
  const events = await ask("list_events", { from: today, to: shift(6) });
  assert.deepEqual(events.events.map((each) => [each.occurrence_date, each.date, each.time]), [[today, today, "10:00"]]);
  assert.equal(events.note, undefined);
  await assert.rejects(ask("list_events", { from: today }), /`to` is needed/);
  await assert.rejects(ask("list_events", { from: "2026-02-30", to: today }), /YYYY-MM-DD/);
  await assert.rejects(ask("list_boards", { area: "nowhere" }), /one of/);
  await assert.rejects(ask("get_board", { id: id(99) }), /no board/);
  assert.equal((await rpc(base, access, "tools/call", { name: "create_item", arguments: {} })).body.error.code, -32602);

  const renewed = await token(base, page, { grant_type: "refresh_token", refresh_token: tokens.refresh_token });
  assert.equal(renewed.status, 200);
  assert.equal((await rpc(base, renewed.access_token, "ping")).status, 200);
});

test("an old device can't undo newer changes", async () => {
  const { tokens } = await signIn(base, key);
  const title = async (n) => (await tool(base, tokens.access_token, "get_board", { id: id(n) })).title;
  await push("mac", { put: [board(1, "새 이름", { updated: 200, data: { area: "projects" } })] });
  await push("phone", { put: [board(1, "옛 이름", { updated: 150, data: { area: "projects" } })] });
  assert.equal(await title(1), "새 이름");
  await push("mac", { put: [board(1, "되돌린 이름", { updated: 100, data: { area: "projects" } })] });
  assert.equal(await title(1), "되돌린 이름", "an undo on the same device counts");

  await push("phone", { del: [{ id: id(4), updated: 50 }] });
  assert.equal(await title(4), "지난 일", "changed since the phone last saw it");
  await push("phone", { del: [{ id: id(4), updated: 100 }] });
  await assert.rejects(title(4), /no board/);
  await push("mac2", { put: [board(4, "지난 일", { data: { area: "archives" } })] });
  await assert.rejects(title(4), /no board/, "a device that missed the deletion can't bring it back");
  await push("phone", { put: [board(4, "지난 일", { data: { area: "archives" } })] });
  assert.equal(await title(4), "지난 일", "an undone deletion comes back");
});

test("settings reach every device, and off leaves nothing", async () => {
  const { tokens } = await signIn(base, key);
  const old = state;
  state = await app(base, key, "scope", { excluded: [id(50)] });
  assert.deepEqual([state.rev, state.excluded], [old.rev + 1, [id(50)]]);
  assert.equal((await app(base, key, "push", { epoch: old.epoch, rev: old.rev, device: "phone", put: [] })).status, 409);
  assert.equal((await push("phone", { put: [{ id: "x", type: "bad" }] })).status, 400);
  assert.ok(state.connections >= 1 && state.last_read);

  const off = await app(base, key, "off");
  assert.deepEqual([off.on, off.connections, off.as_of], [false, 0, null]);
  assert.equal((await rpc(base, tokens.access_token, "ping")).status, 401);
  assert.equal((await push("phone", { put: [] })).status, 410);
  assert.match((await openPage(base)).html, /먼저 보드 앱에서/);
  const again = await app(base, key, "on");
  assert.notEqual(again.epoch, old.epoch);
  assert.deepEqual(again.excluded, [id(50)], "what was kept out stays out");
});
