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

const workloadDefaults = () => ({
    status: "IDLE",
    byDatabase: createWorkloadByDatabase()
});

const scopeDefaults = () => ({
    database: {
        selected: "POSTGRESQL",
        action: "VALIDATE"
    },
    observability: {
        selected: "PMM",
        action: "VALIDATE"
    },
    workload: workloadDefaults()
});

const initialState = {
    scope: "kubernetes", // dbplat-docker-hidden

    byScope: {
        docker: scopeDefaults(),
        kubernetes: scopeDefaults(),
        vm: scopeDefaults(),
        aws: scopeDefaults(),
        azure: scopeDefaults(),
        gcp: scopeDefaults()
    },

    database: {
        selected: "POSTGRESQL",
        action: "VALIDATE"
    },

    observability: {

        selected: "PMM",
        action: "VALIDATE"
    },

    workload: workloadDefaults(),

    pipeline: {
        status: "IDLE"
    },

    runtime: {
        containers: [],
        connectionInfo: null,
        connectionInfoLoading: false,
        connectionInfoError: null,
        kubernetesConnectionInfo: {},
        teardownCheck: {
            loading: false,
            result: null
        }
    },

    logs: {
        content: "",
        note: ""
    },

    ui: {
        busy: false,
        loading: false,
        error: null,
        output: ""
    }
};

export default initialState;
