// The board server: a copy of the boards' text that Claude can read from anywhere.
//   /mcp                  Claude, signed in with OAuth
//   /authorize, /oauth/*  signing in
//   /app/*                the board app, with its own key
import { OAuthProvider } from "@cloudflare/workers-oauth-provider";
import { handleApp } from "./app.js";
import { handleAuthorize } from "./authorize.js";
import { handleMcp } from "./mcp.js";

const pages = {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === "/authorize") return handleAuthorize(request, env);
    if (pathname.startsWith("/app/")) return handleApp(request, env, pathname.slice(5));
    return new Response("Not found", { status: 404 });
  },
};

let provider;

export default {
  fetch(request, env, ctx) {
    provider ??= new OAuthProvider({
      apiRoute: "/mcp",
      apiHandler: { fetch: handleMcp },
      defaultHandler: pages,
      authorizeEndpoint: "/authorize",
      tokenEndpoint: "/oauth/token",
      clientRegistrationEndpoint: "/oauth/register",
      clientIdMetadataDocumentEnabled: true,
      scopesSupported: ["boards:read", "offline_access"],
      requiredScopes: ["boards:read"],
      // Stays signed in while it is used at least once in 90 days.
      refreshTokenIdleTTL: 90 * 86400,
      resourceMetadata: { resource: `${env.PUBLIC_URL}/mcp`, authorization_servers: [env.PUBLIC_URL], resource_name: "보드" },
    });
    return provider.fetch(request, env, ctx);
  },
};
