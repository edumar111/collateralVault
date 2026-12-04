import type { NextConfig } from "next";

const isDev = process.env.NODE_ENV !== "production";

// RPC endpoints the page may call. The wallet extension talks to its own RPC, outside this policy.
const rpcOrigins = ["https://arb1.arbitrum.io"];
if (process.env.NEXT_PUBLIC_ARBITRUM_RPC_URL) {
  rpcOrigins.push(new URL(process.env.NEXT_PUBLIC_ARBITRUM_RPC_URL).origin);
}

/**
 * Content Security Policy.
 * - Scripts only from this origin. 'unsafe-inline' is needed because Next.js inlines its
 *   hydration scripts; removing it requires per-request nonces (dynamic rendering).
 *   External scripts are still blocked, which is what stops injected third-party code.
 * - connect-src limits network calls to the Arbitrum RPC: injected code could not send data
 *   elsewhere or silently swap the RPC.
 * - frame-ancestors 'none' blocks clickjacking (embedding the dApp to trick users into signing).
 */
const csp = [
  "default-src 'self'",
  `script-src 'self' 'unsafe-inline'${isDev ? " 'unsafe-eval'" : ""}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self'",
  `connect-src 'self' ${rpcOrigins.join(" ")}${isDev ? " ws://localhost:*" : ""}`,
  "frame-ancestors 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  "object-src 'none'",
  ...(isDev ? [] : ["upgrade-insecure-requests"]),
].join("; ");

const securityHeaders = [
  { key: "Content-Security-Policy", value: csp },
  { key: "X-Frame-Options", value: "DENY" },
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=(), payment=(), usb=()" },
  { key: "Strict-Transport-Security", value: "max-age=63072000; includeSubDomains; preload" },
];

const nextConfig: NextConfig = {
  reactStrictMode: true,
  poweredByHeader: false,
  // Next 16 writes an AGENTS.md (instructions for AI coding agents) on `next dev`; not wanted here.
  agentRules: false,
  async headers() {
    return [{ source: "/:path*", headers: securityHeaders }];
  },
};

export default nextConfig;
