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
