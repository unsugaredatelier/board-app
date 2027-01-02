// The page Claude opens when the person adds the connector. They prove who they are with the
// 8-digit code the board app shows.
import { AuthorizationError, CimdFetchError } from "@cloudflare/workers-oauth-provider";
import { redeem, readMeta, USER } from "./app.js";

const escape = (value) => String(value).replace(/[&<>"']/g, (char) => `&#${char.charCodeAt(0)};`);

const page = (content) => `<!doctype html>
<html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>보드 연결</title>
<style>
:root { color-scheme: light dark; --paper: #fff; --ink: #1c1c1e; --ink2: #6b6b70; --line: #d9d9dc; --accent: #c8401e; }
@media (prefers-color-scheme: dark) { :root { --paper: #161618; --ink: #f2f2f3; --ink2: #a0a0a6; --line: #3a3a3e; --accent: #ff7a55; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--paper); color: var(--ink); font: 16px/1.55 -apple-system, "Apple SD Gothic Neo", "Noto Sans KR", sans-serif; word-break: keep-all; }
main { max-width: 400px; margin: 0 auto; padding: 72px 24px 48px; }
h1 { font-size: 24px; line-height: 1.3; margin: 0 0 12px; font-weight: 600; }
p { margin: 0 0 16px; color: var(--ink2); }
.problem { color: var(--accent); }
label { display: block; font-size: 14px; color: var(--ink2); margin: 32px 0 4px; }
input { width: 100%; font: inherit; font-size: 28px; letter-spacing: .12em; padding: 8px 0; border: 0; border-bottom: 1px solid var(--line); border-radius: 0; background: none; color: inherit; font-variant-numeric: tabular-nums; }
input:focus { outline: none; border-color: var(--ink); }
.actions { display: flex; gap: 12px; margin-top: 32px; }
button { font: inherit; font-weight: 600; min-height: 48px; padding: 0 20px; border-radius: 10px; border: 1px solid var(--line); background: none; color: inherit; cursor: pointer; }
button.main { flex: 1; background: var(--ink); color: var(--paper); border-color: var(--ink); }
button:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
</style></head><body><main>${content}</main></body></html>`;

function html(content, status = 200, headers = new Headers()) {
  headers.set("Content-Type", "text/html; charset=utf-8");
  headers.set("Cache-Control", "no-store");
  headers.set("X-Frame-Options", "DENY");
  headers.set("Referrer-Policy", "no-referrer");
  return new Response(page(content), { status, headers });
}

const problem = (text, status = 400) => html(`<h1>연결하지 못했어요</h1><p>${escape(text)}</p>`, status);

/** Only Claude: its apps, and Claude Code on the person's own computer. */
const isClaude = (details) => details.redirectIsLoopback || ["claude.ai", "claude.com"].includes(details.redirectHost);

const PROBLEMS = {
  wrong: "코드가 맞지 않아요. 보드 앱에 보이는 숫자 8자리를 다시 확인해 주세요.",
  none: "쓸 수 있는 코드가 없어요. 보드 앱에서 코드를 새로 만들어 주세요.",
};

async function form(oauth, request, trouble) {
  const details = await oauth.describeConsent(request);
  if (!isClaude(details)) return problem("클로드에서 온 요청만 연결할 수 있어요.");
  const consent = await oauth.beginConsent(request);
  return html(`<h1>클로드가 내 보드를 읽게 할까요?</h1>
<p>보드, 태스크, 일정, 메모의 글을 읽을 수 있어요. 고치거나 지울 수는 없어요.</p>
<p>${escape(details.clientName)} 앱의 요청이고, 연결 정보는 <strong>${escape(details.redirectHost)}</strong>에 전달돼요.${details.redirectIsLoopback ? " 내 컴퓨터의 앱에 전달되니, 방금 직접 연결을 시작했을 때만 계속하세요." : ""}</p>
${trouble ? `<p class="problem" role="alert">${escape(PROBLEMS[trouble])}</p>` : ""}
<form method="post">
<input type="hidden" name="handle" value="${escape(consent.handle)}">
<label for="code">보드 앱의 ‘어디서나 클로드’에서 만든 코드</label>
<input id="code" name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="11" autofocus>
<div class="actions"><button class="main" name="decision" value="approve">연결하기</button><button name="decision" value="deny">취소</button></div>
</form>`, 200, consent.headers);
}

export async function handleAuthorize(request, env) {
  const oauth = env.OAUTH_PROVIDER;
  try {
    if (request.method === "GET") {
      const parsed = await oauth.parseAuthRequest(request);
      if ((await readMeta(env.DB)).on !== "1") return problem("먼저 보드 앱에서 ‘어디서나 클로드’를 켜 주세요.");
      return await form(oauth, parsed);
    }
    if (request.method !== "POST") return problem("이 주소는 클로드에서 열어 주세요.", 405);
    const data = await request.formData();
    const handle = String(data.get("handle") ?? "");
    if (data.get("decision") === "deny") {
      const denied = await oauth.denyConsent(request, handle);
      denied.headers.set("Location", denied.redirectTo);
      return new Response(null, { status: 302, headers: denied.headers });
    }
    const approved = await oauth.approveConsent(request, handle);
    const result = await redeem(env.DB, String(data.get("code") ?? ""));
    if (result !== "ok") return await form(oauth, approved.request, result);
    if ((await readMeta(env.DB)).on !== "1") return problem("보드 앱에서 ‘어디서나 클로드’가 꺼졌어요.");
    const { redirectTo } = await oauth.completeAuthorization({
      request: approved.request, userId: USER, metadata: {}, scope: approved.request.scope, props: {},
    });
    approved.headers.set("Location", redirectTo);
    return new Response(null, { status: 302, headers: approved.headers });
  } catch (error) {
    if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
    if (error instanceof AuthorizationError || error instanceof CimdFetchError) {
      return problem("연결 요청이 끝났거나 올바르지 않아요. 클로드에서 연결을 다시 시작해 주세요.");
    }
    throw error;
  }
}
