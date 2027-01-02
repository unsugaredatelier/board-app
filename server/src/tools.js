// The six reading tools, over the copy. Same names, arguments and answers as `BoardTools.swift`,
// plus `as_of`: when a device last brought the copy up to date. The app works out everything that
// needs its own rules (repeats, working days, links between boards) before it sends a board.
import all from "../../connector/server/tools.json";
import { readMeta, setMeta } from "./app.js";

export const tools = all.filter((tool) => tool.annotations.readOnlyHint);
export class Failure extends Error {}

const LIST_LIMIT = 300, CARD_PREVIEW = 4000, CARD_PAGE = 20_000, FOUND_LIMIT = 50;
const fold = (text) => text.normalize("NFC").toLowerCase();

/** Date and time where the person is, as "2026-12-30" and "10:00". */
function clock(ms, timeZone) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat("en-CA", {
    timeZone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  }).formatToParts(ms).map((part) => [part.type, part.value]));
  return { day: `${parts.year}-${parts.month}-${parts.day}`, time: `${parts.hour}:${parts.minute}` };
}

function check(name, args) {
  const schema = tools.find((tool) => tool.name === name)?.inputSchema;
  if (!schema) throw new Failure(`There is no tool named ${name}.`);
  for (const [key, value] of Object.entries(args)) {
    const rule = schema.properties[key];
    if (!rule) throw new Failure(`There is no argument named ${key}.`);
    const fits = rule.type === "integer" ? Number.isInteger(value) && value >= (rule.minimum ?? -Infinity) : typeof value === rule.type;
    if (!fits || (rule.enum && !rule.enum.includes(value))) {
      throw new Failure(`\`${key}\` is not valid.${rule.enum ? ` It is one of: ${rule.enum.join(", ")}.` : ""}`);
    }
    if (rule.description?.startsWith("YYYY-MM-DD") && !isDay(value)) throw new Failure(`\`${key}\` is a date as YYYY-MM-DD.`);
  }
  for (const key of schema.required ?? []) {
    if (args[key] === undefined || args[key] === "") throw new Failure(`\`${key}\` is needed.`);
  }
}

function isDay(text) {
  const date = /^\d{4}-\d{2}-\d{2}$/.test(text) ? new Date(`${text}T00:00:00Z`) : null;
  return date !== null && !Number.isNaN(date.getTime()) && date.toISOString().startsWith(text);
}

/** Every board without its contents: paths and areas need the whole tree. */
class Tree {
  constructor(rows, info, now) {
    this.info = info;
    this.now = now;
    this.boards = new Map(rows.map((row) => [row.id, { id: row.id, parent: row.parent, ...JSON.parse(row.data) }]));
    this.areas = new Map(info.areas.map((area) => [area.id, area]));
  }

  /** This board first, top-level board last. Stops at a repeat. */
  line(board) {
    const line = [], seen = new Set();
    for (let at = board; at && !seen.has(at.id); at = this.boards.get(at.parent)) { seen.add(at.id); line.push(at); }
    return line;
  }

  area(board) { return this.areas.get(this.line(board).at(-1).area); }
  hidden(board) { return this.area(board)?.hidden === true; }

  path(board) {
    const names = this.line(board).map((each) => each.out.title).reverse();
    const area = this.area(board);
    return (area ? [area.name, ...names] : names).join(" › ");
  }

  overdue(board) {
    const { out } = board;
    if (out.kind !== "task" || out.done || !out.date) return false;
    return out.time ? board.due < this.now.ms : out.date < this.now.day;
  }

  summary(board, withPath = true) {
    const result = { id: board.id, ...board.out };
    if (withPath) {
      result.path = this.path(board);
      if (board.affiliations?.length) result.affiliations = board.affiliations;
    }
    if (this.overdue(board)) result.overdue = true;
    return result;
  }

  find(id) {
    const board = this.boards.get(id.toUpperCase());
    if (!board) throw new Failure(`There is no board, task or event with the id ${id} in the copy. It may have been deleted, or belong to something the person keeps out of the copy.`);
    return board;
  }
}

function card(row) {
  const result = { id: row.id, ...JSON.parse(row.data).out };
  if (row.text) result.text = row.text;
  if (row.length > CARD_PREVIEW) result.truncated = "Read the rest with get_card.";
  return result;
}

function listed(key, items) {
  const result = { [key]: items.slice(0, LIST_LIMIT) };
  if (items.length > LIST_LIMIT) result.more = `${items.length - LIST_LIMIT} more are not listed. Ask for a shorter period.`;
  return result;
}

const oneLine = (text) => text.split(/[\r\n]+/).filter(Boolean).join(" ");

/** The place of `query` in a short text with what is around it, or `null`. */
function around(text, query) {
  const found = fold(text ?? "").indexOf(query);
  if (found < 0) return null;
  const all = [...text.normalize("NFC")], at = [...fold(text).slice(0, found)].length;
  const from = Math.max(0, at - 80), to = at + [...query].length + 160;
  return (from > 0 ? "…" : "") + oneLine(all.slice(from, to).join("")) + (to < all.length ? "…" : "");
}

const byText = new Intl.Collator("ko", { numeric: true });
const order = (...keys) => (a, b) => {
  for (const key of keys) {
    const x = key(a), y = key(b);
    if (x !== y) return x < y ? -1 : 1;
  }
  return 0;
};

const run = {
  list_boards(_, tree, args) {
    const archives = args.include_archives ?? args.area === "archives";
    const open = new Map();
    for (const board of tree.boards.values()) {
      if (board.out.kind !== "task" || board.out.done) continue;
      for (const above of tree.line(board).slice(1)) open.set(above.id, (open.get(above.id) ?? 0) + 1);
    }
    const boards = [...tree.boards.values()]
      .filter((board) => board.out.kind === "board" && (args.area ? tree.area(board)?.id === args.area : archives || !tree.hidden(board)))
      .map((board) => {
        const item = { id: board.id, path: tree.path(board) };
        if (board.affiliations?.length) item.affiliations = board.affiliations;
        if (open.has(board.id)) item.open_tasks = open.get(board.id);
        return item;
      })
      .sort((a, b) => byText.compare(a.path, b.path));
    return {
      now: `${tree.now.day} ${tree.now.time}`,
      affiliations: tree.info.affiliations,
      areas: tree.info.areas.map(({ id, name }) => ({ id, name })),
      boards,
    };
  },

  async get_board(db, tree, args) {
    const board = tree.find(args.id);
    const [inside, self] = await db.batch([
      db.prepare(`SELECT id, type, data, substr(body, 1, ${CARD_PREVIEW}) AS text, length(body) AS length FROM records
                  WHERE parent = ? AND type IN ('card', 'arrow') AND deleted = 0`).bind(board.id),
      db.prepare("SELECT extra FROM records WHERE id = ?").bind(board.id),
    ]);
    const extra = JSON.parse(self.results[0]?.extra ?? "{}");
    const rows = inside.results.map((row) => ({ ...row, at: JSON.parse(row.data).at }))
      .sort(order((row) => row.at[0], (row) => row.at[1], (row) => row.at[2]));
    const result = { ...tree.summary(board), cards: rows.filter((row) => row.type === "card").map(card) };
    const arrows = rows.filter((row) => row.type === "arrow").map((row) => JSON.parse(row.data).out);
    if (arrows.length) result.arrows = arrows;
    result.children = [...tree.boards.values()].filter((each) => each.parent === board.id)
      .sort(order((each) => each.sort, (each) => each.created)).map((each) => tree.summary(each, false));
    if (extra.handwriting) result.handwriting = extra.handwriting;
    const links = (extra.links ?? []).map((id) => tree.boards.get(id)).filter(Boolean);
    if (links.length) result.linked_from = links.map((each) => ({ id: each.id, path: tree.path(each) }));
    return result;
  },

  async get_card(db, tree, args) {
    const offset = args.offset ?? 0;
    const row = await db.prepare(`SELECT id, parent, data, substr(body, ?2 + 1, ${CARD_PAGE}) AS page, length(body) AS length
      FROM records WHERE id = ?1 AND type = 'card' AND deleted = 0`).bind(args.id.toUpperCase(), offset).first();
    if (!row) throw new Failure(`There is no card with the id ${args.id} in the copy. It may have been deleted.`);
    const result = { id: row.id, ...JSON.parse(row.data).out, text: row.page, length: row.length };
    if (offset + CARD_PAGE < row.length) result.next_offset = offset + CARD_PAGE;
    const board = tree.boards.get(row.parent);
    if (board) result.board = { id: board.id, path: tree.path(board) };
    return result;
  },

  async search(db, tree, args) {
    const query = fold(args.query.trim());
    if (!query) throw new Failure("`query` is needed.");
    // The searched text starts with the card's own, so a place in one is the same place in the other.
    const { results } = await db.prepare(`SELECT id, type, parent, data, extra->>'handwriting' AS handwriting,
        instr(search, ?1) AS at, length(body) AS size, substr(body, max(1, instr(search, ?1) - 80), min(80, instr(search, ?1) - 1) + length(?1) + 160) AS excerpt
      FROM records WHERE type IN ('board', 'card') AND deleted = 0 AND instr(search, ?1) > 0`).bind(query).all();
    const width = [...query].length;
    const inBody = (row) => row.at + width - 1 <= row.size
      ? (row.at > 81 ? "…" : "") + oneLine(row.excerpt) + (row.at + width + 159 < row.size ? "…" : "") : null;
    const boards = [], cards = [];
    for (const row of results) {
      if (row.type === "card") {
        const board = tree.boards.get(row.parent);
        const { kind, url, file_name } = JSON.parse(row.data).out;
        const excerpt = inBody(row) ?? around(url, query) ?? around(file_name, query);
        if (board && excerpt) cards.push({ id: row.id, kind, excerpt, board: { id: board.id, path: tree.path(board) } });
      } else {
        const board = tree.boards.get(row.id);
        const result = tree.summary(board);
        if (!fold(board.out.title).includes(query)) {
          result.handwriting = around(row.handwriting, query);
          if (!result.handwriting) continue;
        }
        boards.push(result);
      }
    }
    const result = { boards: boards.slice(0, FOUND_LIMIT), cards: cards.slice(0, FOUND_LIMIT) };
    if (boards.length > FOUND_LIMIT || cards.length > FOUND_LIMIT) result.more = "Only the first 50 of each are listed. Use a more exact query.";
    return result;
  },

  list_tasks(_, tree, args) {
    const status = args.status ?? "open";
    const inside = args.board_id ? tree.find(args.board_id) : null;
    const archives = args.include_archives ?? inside !== null;
    const tasks = [...tree.boards.values()].filter((task) => {
      const { kind, done, date } = task.out;
      if (kind !== "task" || (status !== "all" && done !== (status === "done"))) return false;
      if (!archives && tree.hidden(task)) return false;
      if (inside && !tree.line(task).slice(1).includes(inside)) return false;
      if (args.due_from && !(date >= args.due_from)) return false;
      if (args.due_to && !(date <= args.due_to)) return false;
      return true;
    }).sort(order((task) => task.due ?? Infinity, (task) => task.created));
    return listed("tasks", tasks.map((task) => tree.summary(task)));
  },

  async list_events(db, tree, args) {
    const { from, to } = args;
    if (to < from || Date.parse(to) - Date.parse(from) > 399 * 86400_000) throw new Failure("`to` must be on or after `from`, and at most a year later.");
    const { results } = await db.prepare(
      "SELECT id, extra->'spans' AS spans FROM records WHERE type = 'board' AND deleted = 0 AND extra->'spans' IS NOT NULL").all();
    const spans = new Map(results.map((row) => [row.id, JSON.parse(row.spans)]));
    const touches = (day, endDay, endTime) =>
      day <= to && (day >= from || endDay > from || (endDay === from && (endTime === undefined || endTime > "00:00")));
    const found = [];
    for (const event of tree.boards.values()) {
      const { out } = event;
      if (out.kind !== "event" || !out.date || (!args.include_archives && tree.hidden(event))) continue;
      const each = spans.get(event.id)?.map(([slot, date, time, end_date, end_time]) =>
        ({ occurrence_date: slot, date, end_date, ...(time ? { time, end_time } : {}) })) ?? (out.repeat ? [] : [{}]);
      for (const span of each) {
        const item = { ...tree.summary(event), ...span };
        if (touches(item.date, item.end_date, item.end_time)) found.push(item);
      }
    }
    found.sort(order((item) => item.date, (item) => item.time ?? "00:00"));
    const result = listed("events", found);
    const [start, end] = tree.info.window;
    if (spans.size && (from < start || to > end)) result.note = `Repeating events are only known from ${start} to ${end}.`;
    return result;
  },
};

/** Runs one tool. `now` can be set by tests. */
export async function call(db, name, args = {}, now = Date.now()) {
  check(name, args);
  const [boards, info] = await db.batch([
    db.prepare("SELECT id, parent, data FROM records WHERE type = 'board' AND deleted = 0"),
    db.prepare("SELECT data FROM records WHERE type = 'info' AND deleted = 0"),
  ]);
  const meta = await readMeta(db);
  if (meta.on !== "1" || !info.results.length || !meta.as_of) {
    throw new Failure("The copy of the boards is not ready yet. Ask the person to open the board app (보드) and wait a moment.");
  }
  const about = JSON.parse(info.results[0].data);
  const tree = new Tree(boards.results, about, { ms: now, ...clock(now, about.time_zone) });
  const result = await run[name](db, tree, args);
  await setMeta(db, "last_read", now).run();
  const as = clock(Number(meta.as_of), about.time_zone);
  return { ...result, as_of: `${as.day} ${as.time}` };
}
