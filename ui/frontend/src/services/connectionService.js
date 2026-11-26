import { PROXY_ORIGIN } from "./hosts"; // dbplat-same-host-api
/**
 * ui/frontend/src/services/connectionService.js
 *
 * Connection info service.
 *
 * Encapsulates all interaction with the backend connection-info endpoints.
 * React components should consume this module instead of calling
 * fetch() directly.
 */

const API_BASE = `${PROXY_ORIGIN}/api`;

/**
 * Retrieve Docker-scope connection info. Throws with the backend's own
 * error message on a non-OK response — matches the original
 * toggleConnectionInfo handler exactly (App.jsx line 441:
 * `if (!response.ok) throw new Error(data.error || '...')`).
 *
 * @returns {Promise<Object>}
 */
export async function getConnectionInfo() {
    const response = await fetch(`${API_BASE}/connection-info`);
    const data = await response.json();

    if (!response.ok) {
        throw new Error(data.error || "Failed to load connection info.");
    }

    return data;
}

/**
 * Retrieve Kubernetes-scope connection info for a single platform.
 *
 * Deliberately does NOT check response.ok — the original call site
 * (App.jsx line 454, inside a per-platform Promise.all) never checked
 * it either, and only catches genuine network-level failures. This
 * preserves that: whatever JSON the backend returns, even an error
 * body on a non-2xx response, is passed through as-is, so one
 * platform's failure never breaks the other two in the same batch.
 *
 * @param {string} platform
 * @returns {Promise<Object>}
 */
export async function getKubernetesConnectionInfo(platform) {
    const response = await fetch(`${API_BASE}/connection-info/${platform}/kubernetes`);
    return response.json();
}
