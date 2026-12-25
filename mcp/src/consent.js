// The consent screen is the password gate: whoever enters MCP_ACCESS_PASSWORD
// connects an AI app. The provider's one-time handle binds the form to the browser.
import { secretMatches } from './auth.js';

export const OWNER = 'bnpb-owner';

export async function handleConsent(request, env) {
  const helpers = env.OAUTH_PROVIDER;
  if (request.method !== 'GET' && request.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: { allow: 'GET, POST' } });
  }
  const authRequest = await helpers.parseAuthRequest(request);
  if (request.method === 'GET') return form(helpers, authRequest);

  const { success } = await env.CONSENT_LIMIT.limit({ key: request.headers.get('cf-connecting-ip') ?? 'unknown' });
  if (!success) return form(helpers, authRequest, 'Too many attempts. Wait a minute and try again.', 429);

  const body = await request.formData();
  if (!(await secretMatches(String(body.get('password') ?? ''), env.MCP_ACCESS_PASSWORD))) {
    return form(helpers, authRequest, 'That password was not accepted.', 401);
  }
  const approved = await helpers.approveConsent(request, String(body.get('handle') ?? ''), { scope: authRequest.scope });
  const { redirectTo } = await helpers.completeAuthorization({
    request: approved.request,
    userId: OWNER,
    metadata: {},
    scope: approved.request.scope,
    props: {},
  });
  const headers = new Headers(approved.headers);
  headers.set('location', redirectTo);
  return new Response(null, { status: 302, headers });
}

async function form(helpers, authRequest, error, status = 200) {
  const consent = await helpers.beginConsent(authRequest);
  const headers = new Headers(consent.headers);
  headers.set('content-type', 'text/html; charset=utf-8');
  headers.set('cache-control', 'no-store');
  headers.set('content-security-policy', "frame-ancestors 'none'");
  headers.set('x-frame-options', 'DENY');
  return new Response(page(new URL(authRequest.redirectUri).hostname, consent.handle, error), { status, headers });
}

const escape = (value) => String(value).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

const page = (client, handle, error) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Connect to BNPB</title>
<style>
  :root { color-scheme: light dark; --bg:#f1f5f2; --card:#fff; --line:#e6ebe7; --ink:#0f1512; --soft:#57635c; --go:#0d7a4f; --bad:#b8543a; }
  @media (prefers-color-scheme: dark) { :root { --bg:#0f1311; --card:#151a17; --line:#2b332d; --ink:#e9efeb; --soft:#9aa79f; --go:#22a36d; --bad:#e07a5f; } }
  body { margin:0; min-height:100vh; display:grid; place-items:center; background:var(--bg); color:var(--ink); font:15px/1.5 system-ui, sans-serif; }
  main { width:min(24rem, calc(100vw - 2rem)); box-sizing:border-box; padding:1.5rem; background:var(--card); border:1px solid var(--line); border-radius:16px; }
  h1 { font-size:1.15rem; margin:0 0 .5rem; }
  p { color:var(--soft); margin:0 0 1rem; }
  label { display:block; font-weight:600; margin-bottom:.35rem; }
  input[type=password] { width:100%; box-sizing:border-box; padding:.7rem .8rem; border-radius:13px; border:1px solid var(--line); background:var(--bg); color:inherit; font:inherit; }
  .error { color:var(--bad); margin:.6rem 0 0; }
  button { margin-top:1rem; width:100%; padding:.8rem; border:0; border-radius:13px; background:var(--go); color:#fff; font:600 1rem system-ui, sans-serif; cursor:pointer; }
</style>
</head>
<body>
<main>
  <h1>Connect ${escape(client)} to BNPB</h1>
  <p>It will be able to read the names, nicknames, places and stages you published, and queue changes that you review in BNPB. It cannot see notes, interactions, prayers, email or phone.</p>
  <form method="post">
    <input type="hidden" name="handle" value="${escape(handle)}">
    <label for="password">Access password</label>
    <input id="password" name="password" type="password" autocomplete="current-password" required autofocus>
    ${error ? `<p class="error" role="alert">${escape(error)}</p>` : ''}
    <button type="submit">Connect</button>
  </form>
</main>
</body>
</html>`;
