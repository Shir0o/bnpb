// Cloudflare Worker: OAuth 2.1 server, MCP server and the BNPB app's sync endpoints.
import OAuthProvider from '@cloudflare/workers-oauth-provider';
import { MIN_PASSWORD_LENGTH, MIN_SYNC_TOKEN_LENGTH, isConfigured } from './auth.js';
import { handleConsent } from './consent.js';
import { handleMcp } from './mcp.js';
import { handleSync } from './sync.js';

export { BnpbStore } from './store.js';

const store = (env) => env.STORE.getByName('bnpb');

const site = {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === '/authorize') return handleConsent(request, env);
    if (pathname === '/sync' || pathname.startsWith('/changes')) return handleSync(request, env, store(env));
    return new Response('Not found', { status: 404 });
  },
};

const mcp = { fetch: (request, env) => handleMcp(request, store(env)) };

// The resource identifier must be the origin clients connect to, so there is
// one provider per origin. Cloudflare only routes this Worker's own hosts here.
let provider;
let providerOrigin;

function providerFor(origin) {
  if (providerOrigin !== origin) {
    provider = new OAuthProvider({
      apiRoute: '/mcp',
      apiHandler: mcp,
      defaultHandler: site,
      authorizeEndpoint: '/authorize',
      tokenEndpoint: '/token',
      clientRegistrationEndpoint: '/register',
      resourceMetadata: { resource: `${origin}/mcp`, resource_name: 'BNPB' },
      scopesSupported: ['contacts'],
      accessTokenTTL: 60 * 60,
      refreshTokenTTL: 30 * 24 * 60 * 60,
      clientRegistrationTTL: 90 * 24 * 60 * 60,
      clientIdMetadataDocumentEnabled: false,
    });
    providerOrigin = origin;
  }
  return provider;
}

export default {
  async fetch(request, env, ctx) {
    if (!isConfigured(env)) {
      const error = `Set the secrets MCP_ACCESS_PASSWORD (${MIN_PASSWORD_LENGTH}+ characters) and BNPB_SYNC_TOKEN (${MIN_SYNC_TOKEN_LENGTH}+ characters).`;
      return Response.json({ error }, { status: 503 });
    }
    const { protocol, hostname, origin } = new URL(request.url);
    if (protocol !== 'https:' && hostname !== 'localhost') {
      return Response.json({ error: 'Use https.' }, { status: 403 });
    }
    return providerFor(origin).fetch(request, env, ctx);
  },
};
