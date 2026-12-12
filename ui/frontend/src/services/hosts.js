// dbplat-same-host-api (24 Nov 2026)
// The UI calls the Node proxy (:9999) and the Go backend (:8080) on the SAME host it
// was opened from. Opened at http://127.0.0.1:5173/ it uses IPv4 throughout, which is
// what Lima (Linux VM on the Mac) and WSL2 forward. The old hard-coded "localhost" let
// Chrome try IPv6 (::1) or reuse stale connections after switching between the Mac copy
// and the Linux copy: HOST showed "?", the feed froze, scopes would not switch.
// Opened at http://localhost:5173/ everything behaves exactly as before.
const raw =
  (typeof window !== "undefined" && window.location && window.location.hostname) ||
  "127.0.0.1";
// IPv6 literal without brackets (some browsers) -> add them for a URL
const host = raw.includes(":") && !raw.startsWith("[") ? `[${raw}]` : raw;

export const PROXY_ORIGIN = `http://${host}:9999`;
export const BACKEND_ORIGIN = `http://${host}:8080`;

// runshore-web-host-v1 (12 Dec 2026): PMM (:18443) and Splunk (:18000) links point at the same
// host RunShore was opened from. Opened at 127.0.0.1 or localhost nothing changes; opened at a
// server's address (RunShore on its own machine) the link uses that address, not 127.0.0.1.
const LOOPBACK = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);
export function onRunShoreHost(url) {
  if (!url || LOOPBACK.has(raw)) return url;
  try {
    const u = new URL(url);
    if (!LOOPBACK.has(u.hostname)) return url;
    u.hostname = host;
    return u.toString();
  } catch {
    return url;
  }
}
