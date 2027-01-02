// Puts the server on the Cloudflare account in CLOUDFLARE_ACCOUNT_ID. Safe to run again: what is
// there already is used. `--address` only looks up the address, for building the app.
// The repository is public, so the address and the ids never show in its logs.
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { appendFileSync, readFileSync, writeFileSync } from "node:fs";

const NAME = "board";
const { CLOUDFLARE_ACCOUNT_ID: account, CLOUDFLARE_API_TOKEN: apiToken, GITHUB_ACTIONS, GITHUB_ENV } = process.env;
const lookup = process.argv.includes("--address");

if (!account || !apiToken) {
  if (lookup) { console.log("No Cloudflare account is set: building without a server address."); process.exit(0); }
  console.error("::error::Missing secrets: CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN");
  process.exit(1);
}

const hide = (text) => { if (GITHUB_ACTIONS) console.log(`::add-mask::${text}`); };

/** `null` when there is no such thing. */
async function api(method, path, body) {
  const response = await fetch(`https://api.cloudflare.com/client/v4/accounts/${account}/${path}`, {
    method, headers: { Authorization: `Bearer ${apiToken}`, "Content-Type": "application/json" }, body: body && JSON.stringify(body),
  });
  if (method === "GET" && response.status === 404) return null;
  const answer = await response.json().catch(() => null);
  if (!answer?.success) {
    const why = answer?.errors?.map((each) => `${each.message} (${each.code})`).join("; ");
    throw new Error(`Cloudflare refused ${method} ${path.split("?")[0]}: HTTP ${response.status} ${why ?? ""}`);
  }
  return answer.result;
}

async function address() {
  const found = await api("GET", "workers/subdomain");
  const subdomain = found?.subdomain;
  if (subdomain) hide(subdomain);
  return subdomain ? `https://${NAME}.${subdomain}.workers.dev` : null;
}

async function main() {
  if (lookup) {
    const url = await address();
    const deployed = url && (await api("GET", `workers/scripts/${NAME}/subdomain`))?.enabled;
    if (deployed) appendFileSync(GITHUB_ENV, `BOARD_SERVER_URL=${url}\n`);
    console.log(deployed ? "Building with the server address." : "The server isn't deployed: building without its address.");
    return;
  }

  let url = await address();
  if (!url) {
    const subdomain = `board-${randomBytes(5).toString("hex")}`;
    hide(subdomain);
    await api("PUT", "workers/subdomain", { subdomain });
    url = await address();
  }

  const databases = await api("GET", `d1/database?name=${NAME}&per_page=100`);
  const database = databases.find((each) => each.name === NAME) ?? await api("POST", "d1/database", { name: NAME });
  const title = `${NAME}-oauth`;
  const spaces = await api("GET", "storage/kv/namespaces?per_page=1000");
  const space = spaces.find((each) => each.title === title) ?? await api("POST", "storage/kv/namespaces", { title });
  hide(database.uuid);
  hide(space.id);

  const config = new URL("wrangler.deploy.toml", import.meta.url);
  let text = readFileSync(new URL("wrangler.toml", import.meta.url), "utf8");
  for (const [from, to] of [
    ["00000000-0000-0000-0000-000000000000", database.uuid],
    [/"0{32}"/, `"${space.id}"`],
    ["http://localhost:8787", url],
    ["compatibility_date", "workers_dev = true\npreview_urls = false\ncompatibility_date"],
  ]) {
    if (text.search(from) < 0) throw new Error(`wrangler.toml has no ${from}`);
    text = text.replace(from, to);
  }
  writeFileSync(config, text);

  const wrangler = (...args) => execFileSync("npx", ["wrangler", ...args, "--config", config.pathname], {
    cwd: new URL(".", import.meta.url), stdio: "inherit", env: { ...process.env, CI: "1", WRANGLER_SEND_METRICS: "false" },
  });
  wrangler("d1", "migrations", "apply", NAME, "--remote");
  wrangler("deploy");

  // A new workers.dev name takes a moment to answer.
  for (let i = 0; i < 24; i++) {
    const response = await fetch(`${url}/mcp`, { method: "POST" }).catch(() => null);
    if (response?.status === 401) { console.log("The server is up and asks for a sign-in."); return; }
    await new Promise((resolve) => setTimeout(resolve, 5000));
  }
  throw new Error("Deployed, but the server doesn't answer as it should.");
}

await main().catch((error) => { console.error(`::error::${error.message}`); process.exit(1); });
