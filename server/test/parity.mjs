// The app's tests put boards on this server with the app's own upload code and write down what
// `BoardTools` answers for them (CopyParityTests). Claude has to get the same answers here. macOS only.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { signIn, startServer, tool } from "./helpers.mjs";

const server = await startServer(8792);
const folder = mkdtempSync(join(tmpdir(), "board-parity-"));
try {
  const file = join(folder, "expected.json");
  execFileSync("swift", ["test", "--package-path", new URL("../../Packages/BoardData", import.meta.url).pathname, "--filter", "CopyParityTests"],
    { stdio: "inherit", env: { ...process.env, BOARD_SERVER: server.base, BOARD_PARITY_FILE: file } });
  const { key, calls } = JSON.parse(readFileSync(file, "utf8"));
  const { tokens } = await signIn(server.base, key);
  // Ties may come in another order, and Korean collation differs a little between the two.
  const sorted = (items) => [...items].sort((a, b) => (JSON.stringify(a) < JSON.stringify(b) ? -1 : 1));
  let different = 0;
  for (const { name, arguments: args, answer } of calls) {
    const copy = await tool(server.base, tokens.access_token, name, args);
    assert.ok(copy.as_of);
    for (const each of [copy, answer]) {
      delete each.as_of;
      delete each.now;
      for (const list of ["boards", "cards", "tasks", "events"]) {
        if (each[list] && name !== "get_board") each[list] = sorted(each[list].map((item) => Object.fromEntries(Object.entries(item).sort())));
      }
    }
    try { assert.deepEqual(copy, answer); } catch (error) {
      different += 1;
      console.error(`${name} ${JSON.stringify(args)}: ${error.message}`);
    }
  }
  assert.equal(different, 0, "Some answers differ");
  console.log(`${calls.length} answers are the same.`);
} catch (error) {
  console.error(error);
  process.exitCode = 1;
} finally {
  server.stop();
  rmSync(folder, { recursive: true, force: true });
}
