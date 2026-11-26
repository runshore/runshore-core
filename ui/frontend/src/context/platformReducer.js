import initialState from "./initialState";

const DATABASE_KEYS = [
    "POSTGRESQL",
    "MONGODB",
    "MYSQL",
    "SYBASE"
];

const createWorkloadByDatabase = () =>
    DATABASE_KEYS.reduce((result, database) => {
        result[database] = {
            status: "IDLE"
        };
        return result;
    }, {});

const createWorkloadDefaults = () => ({
    status: "IDLE",
    byDatabase: createWorkloadByDatabase()
});

const createScopeDefaults = () => ({
    database: {
        selected: "POSTGRESQL",
        action: "VALIDATE"
    },
    observability: {
        selected: "PMM",
        action: "VALIDATE"
    },
    workload: createWorkloadDefaults()
});

function normalizeDatabase(database) {
    const value = String(database || "")
        .trim()
        .toUpperCase();

    if (value === "POSTGRES") {
        return "POSTGRESQL";
    }

    return value;
}

export function getDatabaseWorkloadStatus(workload, database) {
    const key = normalizeDatabase(database);

    return (
        workload?.byDatabase?.[key]?.status ||
        "IDLE"
    );
}

function mirrorScope(state, scope) {
    const scopeState =
        state.byScope[scope] ||
        createScopeDefaults();

    const selectedDB =
        scopeState.database.selected;

    const workload = {
        ...scopeState.workload,
        status: getDatabaseWorkloadStatus(
            scopeState.workload,
            selectedDB
        )
    };

    return {
        database: scopeState.database,
        observability: scopeState.observability,
        workload
    };
}

function withScopedUpdate(state, key, partial) {
    const scope = state.scope;

    const currentScope =
        state.byScope[scope] ||
        createScopeDefaults();

    const updatedSlice = {
        ...currentScope,
        [key]: {
            ...currentScope[key],
            ...partial
        }
    };

    return {
        ...state,
        byScope: {
            ...state.byScope,
            [scope]: updatedSlice
        },
        ...mirrorScope(
            {
                ...state,
                byScope: {
                    ...state.byScope,
                    [scope]: updatedSlice
                }
            },
            scope
        )
    };
}

export default function platformReducer(state, action) {
    switch (action.type) {

        case "SET_SCOPE": {
            const newScope = action.scope;

            return {
                ...state,
                scope: newScope,
                ...mirrorScope(state, newScope)
            };
        }

        case "SET_DATABASE": {
            return withScopedUpdate(
                state,
                "database",
                action.database
            );
        }

        case "SET_OBSERVABILITY": {
            return withScopedUpdate(
                state,
                "observability",
                action.observability
            );
        }

        case "SET_WORKLOAD": {
            const scope = state.scope;

            const currentScope =
                state.byScope[scope] ||
                createScopeDefaults();

            const database =
                normalizeDatabase(
                    action.database ||
                    currentScope.database.selected
                );

            const status =
                action.workload?.status || "UNKNOWN";

            const currentWorkload =
                currentScope.workload ||
                createWorkloadDefaults();

            const updatedByDatabase = {
                ...currentWorkload.byDatabase,
                [database]: {
                    ...(currentWorkload.byDatabase?.[database] || {}),
                    status
                }
            };

            const updatedWorkload = {
                ...currentWorkload,
                byDatabase: updatedByDatabase,
                status:
                    database ===
                    currentScope.database.selected
                        ? status
                        : getDatabaseWorkloadStatus(
                            {
                                ...currentWorkload,
                                byDatabase:
                                    updatedByDatabase
                            },
                            currentScope.database.selected
                        )
            };

            const updatedScope = {
                ...currentScope,
                workload: updatedWorkload
            };

            return {
                ...state,
                byScope: {
                    ...state.byScope,
                    [scope]: updatedScope
                },
                workload: {
                    ...updatedWorkload
                }
            };
        }

        case "SET_PIPELINE":
            return {
                ...state,
                pipeline: {
                    ...state.pipeline,
                    ...action.pipeline
                }
            };

        case "SET_RUNTIME":
            return {
                ...state,
                runtime: {
                    ...state.runtime,
                    ...action.runtime
                }
            };

        case "SET_CONNECTION_INFO":
            return {
                ...state,
                runtime: {
                    ...state.runtime,
                    connectionInfo: action.payload
                }
            };

        case "SET_CONNECTION_INFO_LOADING":
            return {
                ...state,
                runtime: {
                    ...state.runtime,
                    connectionInfoLoading:
                        action.payload !== undefined
                            ? action.payload
                            : true
                }
            };

        case "SET_CONNECTION_INFO_ERROR":
            return {
                ...state,
                runtime: {
                    ...state.runtime,
                    connectionInfoError: action.payload
                }
            };

        case "SET_KUBERNETES_CONNECTION_INFO":
            return {
                ...state,
                runtime: {
                    ...state.runtime,
                    kubernetesConnectionInfo:
                        action.payload
                }
            };

        case "SET_LOGS":
            return {
                ...state,
                logs: {
                    ...state.logs,
                    ...action.logs
                }
            };

        case "APPEND_LOGS":
            return {
                ...state,
                logs: {
                    ...state.logs,
                    content:
                        state.logs.content +
                        action.content
                }
            };

        case "CLEAR_LOGS":
            return {
                ...state,
                logs: {
                    ...initialState.logs
                }
            };

        case "SET_UI":
            return {
                ...state,
                ui: {
                    ...state.ui,
                    ...action.ui
                }
            };

        case "RESET_WORKSPACE": {
            const scope = state.scope;

            return {
                ...initialState,
                scope,
                byScope: {
                    ...state.byScope,
                    [scope]: createScopeDefaults()
                }
            };
        }

        default:
            return state;
    }
}
