import { useCallback, useEffect, useState } from 'react';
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
    const [connectionInfo, setConnectionInfo] = useState(null);
    const [connectionInfoLoading, setConnectionInfoLoading] = useState(false);
    const [connectionInfoError, setConnectionInfoError] = useState(null);

    const loadConnectionInfo = useCallback(async () => {
        setConnectionInfoLoading(true);
        setConnectionInfoError(null);

        try {
            const data = await getConnectionInfo();
            setConnectionInfo(data);
        } catch (err) {
            setConnectionInfoError(
                err instanceof Error
                    ? err.message
                    : String(err)
            );
        } finally {
            setConnectionInfoLoading(false);
        }
    }, []);

    useEffect(() => {
        setConnectionInfo(null);
        setConnectionInfoError(null);

        if (!connectionInfoOpen) {
            return;
        }

        loadConnectionInfo();
    }, [domainScope, connectionInfoOpen, loadConnectionInfo]);

    const toggleConnectionInfo = () => {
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
