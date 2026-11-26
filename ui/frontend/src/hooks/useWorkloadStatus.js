import { useEffect, useCallback } from "react";
import usePlatform from "./usePlatform";
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

function normalizeDatabase(target) {
    const value = String(target || "")
        .trim()
        .toUpperCase();

    if (value === "POSTGRES") {
        return "POSTGRESQL";
    }

    return value;
}

function normalizeTargetId(target) {
    const database = normalizeDatabase(target);

    return database === "POSTGRESQL"
        ? "postgres"
        : database.toLowerCase();
}

export default function useWorkloadStatus({
    selectedDB,
    domainScope,
}) {
    const { dispatch } = usePlatform();

    const checkWorkloadStatus = useCallback(
        async (targetName) => {
            const database =
                normalizeDatabase(targetName);

            const targetId =
                normalizeTargetId(targetName);

            try {
                const response = await fetch(
                    `${PROXY_ORIGIN}/api/execute`,
                    {
                        method: "POST",
                        headers: {
                            "Content-Type": "application/json",
                        },
                        body: JSON.stringify({
                            type: "DATABASE",
                            target: targetId,
                            database: targetId,
                            action: "WORKLOAD STATUS",
                            scope: domainScope,
                        }),
                    }
                );

                const data =
                    await response.json();

                const text = String(
                    data.output ||
                    data.status ||
                    ""
                ).toUpperCase();

                dispatch({
                    type: "SET_WORKLOAD",
                    database,
                    workload: {
                        status:
                            text.includes("RUNNING")
                                ? "RUNNING"
                                : "IDLE",
                    },
                });
            } catch (error) {
                console.error(
                    "Failed to determine workload status:",
                    error
                );

                dispatch({
                    type: "SET_WORKLOAD",
                    database,
                    workload: {
                        status: "UNKNOWN",
                    },
                });
            }
        },
        [dispatch, domainScope]
    );

    useEffect(() => {
        if (
            !selectedDB ||
            selectedDB === "NONE"
        ) {
            return;
        }

        checkWorkloadStatus(selectedDB);

        const poller = setInterval(() => {
            checkWorkloadStatus(selectedDB);
        }, 4000);

        return () => clearInterval(poller);
    }, [
        selectedDB,
        checkWorkloadStatus
    ]);

    return {
        checkWorkloadStatus,
    };
}
