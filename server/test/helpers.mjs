// Runs the server on this computer with an empty database and signs in the way Claude does.
import { spawn, execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const CALLBACK = "https://claude.ai/api/mcp/auth_callback";
const root = new URL("..", import.meta.url).pathname;

export async function startServer(port) {
  const base = `http://localhost:${port}`;
  const store = mkdtempSync(join(tmpdir(), "board-server-"));
  const wrangler = join(root, "node_modules/.bin/wrangler");
  const env = { ...process.env, CI: "1", WRANGLER_SEND_METRICS: "false" };
  execFileSync(wrangler, ["d1", "migrations", "apply", "board", "--local", "--persist-to", store], { cwd: root, env, stdio: "pipe" });
  let log = "";
  const child = spawn(wrangler, ["dev", "--port", String(port), "--inspector-port", "0", "--persist-to", store, "--var", `PUBLIC_URL:${base}`],
    { cwd: root, env, detached: true });
  for (const stream of [child.stdout, child.stderr]) stream.on("data", (chunk) => { log += chunk; });
  for (let i = 0; ; i++) {
    if (await fetch(`${base}/`).then(() => true, () => false)) break;
    if (i > 120 || child.exitCode !== null) throw new Error(`The server did not start:\n${log}`);
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return {
    base,
    log: () => log,
    stop() {
      process.kill(-child.pid, "SIGTERM");
      rmSync(store, { recursive: true, force: true });
    },
  };
}

export const newKey = () => randomBytes(32).toString("hex");

export async function app(base, key, action, body = {}) {
  const response = await fetch(`${base}/app/${action}`, { method: "POST", headers: { Authorization: `Bearer ${key}` }, body: JSON.stringify(body) });
  return { status: response.status, ...(await response.json()) };
}

/** Opens the sign-in page. Returns what is needed to fill in its form. */
export async function openPage(base, redirect = CALLBACK) {
  const client = await (await fetch(`${base}/oauth/register`, {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ client_name: "Claude <b>", redirect_uris: [redirect], token_endpoint_auth_method: "none", grant_types: ["authorization_code", "refresh_token"], response_types: ["code"] }),
  })).json();
  const verifier = randomBytes(32).toString("base64url");
  const url = `${base}/authorize?${new URLSearchParams({
    response_type: "code", client_id: client.client_id, redirect_uri: redirect, state: "s1", scope: "boards:read offline_access", resource: `${base}/mcp`,
    code_challenge: createHash("sha256").update(verifier).digest("base64url"), code_challenge_method: "S256",
  })}`;
  const response = await fetch(url, { redirect: "manual" });
  return { url, client, verifier, redirect, ...(await read(response)) };
}

async function read(response) {
  const html = await response.text();
  const cookie = response.headers.getSetCookie().filter((each) => !/Max-Age=0/i.test(each)).map((each) => each.split(";")[0]).join("; ");
  return { status: response.status, html, cookie, handle: /name="handle" value="([^"]+)"/.exec(html)?.[1], location: response.headers.get("Location") };
}

export async function submit(page, code, decision = "approve") {
  const response = await fetch(page.url, {
    method: "POST", redirect: "manual", headers: { Cookie: page.cookie, Origin: new URL(page.url).origin },
    body: new URLSearchParams({ handle: page.handle, code, decision }),
  });
  return { ...page, ...(await read(response)) };
}

export async function token(base, page, grant) {
  const response = await fetch(`${base}/oauth/token`, { method: "POST", body: new URLSearchParams({ client_id: page.client.client_id, ...grant }) });
  return { status: response.status, ...(await response.json()) };
}

/** The whole sign-in. Returns the tokens. */
export async function signIn(base, key) {
  const { code } = await app(base, key, "pair");
  const page = await submit(await openPage(base), `${code.slice(0, 4)} ${code.slice(4)}`);
  if (page.status !== 302) throw new Error(page.html);
  const tokens = await token(base, page, {
    grant_type: "authorization_code", code: new URL(page.location).searchParams.get("code"), redirect_uri: page.redirect, code_verifier: page.verifier,
  });
  return { page, tokens };
}

export async function rpc(base, access, method, params) {
  const response = await fetch(`${base}/mcp`, {
    method: "POST", headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json", Accept: "application/json, text/event-stream" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
  });
  return { status: response.status, body: response.status === 200 ? await response.json() : null };
}

/** Calls a tool and returns its answer, or throws what it said. */
export async function tool(base, access, name, args = {}) {
  const { status, body } = await rpc(base, access, "tools/call", { name, arguments: args });
  if (status !== 200) throw new Error(`HTTP ${status}`);
  const text = body.result.content[0].text;
  if (body.result.isError) throw new Error(text);
  return JSON.parse(text);
}
