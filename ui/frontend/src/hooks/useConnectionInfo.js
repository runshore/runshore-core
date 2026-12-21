import { useEffect, useState } from 'react';
import { getConnectionInfo } from '../services/connectionService';

/**
 * Owns the Connection Info panel state and retrieval lifecycle.
 *
 * Connection information is scope-aware at the backend. The hook therefore
 * uses one discovery request and refreshes it whenever the active scope
 * changes while the panel is open.
 *
 * @param {string} domainScope
 */
export default function useConnectionInfo(domainScope) {
    const [connectionInfoOpen, setConnectionInfoOpen] = useState(false);
    // The panel shows the answer for ONE request: this scope, opened this time. Any other
    // scope, or a new opening, starts clean (derived from the key; nothing is reset in an effect).
    const [openCount, setOpenCount] = useState(0);
    const [result, setResult] = useState({ key: null, data: null, error: null });
    const requestKey = connectionInfoOpen ? `${String(domainScope ?? "")}|${openCount}` : null;
    const current = result.key === requestKey ? result : null;
    const connectionInfo = current ? current.data : null;
    const connectionInfoError = current ? current.error : null;
    const connectionInfoLoading = requestKey !== null && current === null;

    useEffect(() => {
        if (requestKey === null) {
            return undefined;
        }
        let gone = false;
        getConnectionInfo()
            .then((data) => { if (!gone) setResult({ key: requestKey, data, error: null }); })
            .catch((err) => {
                if (!gone) {
                    setResult({ key: requestKey, data: null, error: err instanceof Error ? err.message : String(err) });
                }
            });
        return () => { gone = true; };
    }, [requestKey]);

    const toggleConnectionInfo = () => {
        setOpenCount((n) => n + 1);
        setConnectionInfoOpen((open) => !open);
    };

    return {
        connectionInfoOpen,
        connectionInfo,
        connectionInfoLoading,
        connectionInfoError,
        toggleConnectionInfo,
    };
}
