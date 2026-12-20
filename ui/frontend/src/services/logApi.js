import { PROXY_ORIGIN } from "./hosts"; // dbplat-same-host-api
/**
 * ui/frontend/src/services/logApi.js
 *
 * Log API service.
 *
 * Encapsulates all interaction with the backend log endpoints.
 * React components should consume this module instead of calling
 * fetch() directly.
 */

const API_BASE = `${PROXY_ORIGIN}/api`;

/**
 * Perform a GET request and return parsed JSON.
 *
 * @param {string} url
 * @returns {Promise<Object>}
 */
async function get(url) {
    const response = await fetch(url);

    let payload = {};

    try {
        payload = await response.json();
    } catch (error) {
        throw new Error("Backend returned an invalid JSON response.", { cause: error });
    }

    if (!response.ok) {
        throw new Error(
            payload.error ||
            `Request failed (${response.status})`
        );
    }

    return payload;
}

/**
 * Retrieve the latest log for a lifecycle operation.
 *
 * @param {string} kind
 * @returns {Promise<Object>}
 */
export async function getLatestLog(kind = "deploy") {
    const query = new URLSearchParams({ kind });

    return get(`${API_BASE}/logs/latest?${query.toString()}`);
}

/**
 * Retrieve additional log output.
 *
 * @param {string} file
 * @param {number} offset
 * @returns {Promise<Object>}
 */
export async function tailLog(file, offset = 0) {
    const query = new URLSearchParams({
        file,
        offset: String(offset)
    });

    return get(`${API_BASE}/logs/tail?${query.toString()}`);
}
