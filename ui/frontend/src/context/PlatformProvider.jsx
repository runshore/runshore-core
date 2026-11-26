import React, { useMemo, useReducer } from "react";
import PlatformContext from "./PlatformContext";
import platformReducer from "./platformReducer";
import initialState from "./initialState";

export default function PlatformProvider({ children }) {
    const [state, dispatch] = useReducer(
        platformReducer,
        initialState
    );

    const value = useMemo(
        () => ({
            state,
            dispatch,
        }),
        [state]
    );

    return (
        <PlatformContext.Provider value={value}>
            {children}
        </PlatformContext.Provider>
    );
}
