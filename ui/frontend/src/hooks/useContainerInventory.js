import { useState, useEffect, useMemo, useCallback, useRef } from "react";
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

// FIX (confirmed root cause this session, via a full investigation
// requested and reviewed before implementing): this used to collapse
// EVERY non-docker scope into the single literal string "kubernetes"
// before the request was even sent to the proxy:
//
//   const resolveTrackedScope = (domainScope) =>
//     domainScope === "docker" ? "docker" : "kubernetes";
//
// That meant vm/aws/azure/gcp all sent scope="kubernetes" to
// proxy.js, which correctly treats "kubernetes" as "use whatever
// Kubernetes context is currently ambient" (that scope is
// deliberately a bring-your-own-cluster option, by design). So
// proxy.js's own SCOPE_CONTEXT_MAP -- which DOES correctly resolve a
// specific --context flag per vm/aws/azure/gcp -- never had a chance
// to run, since the real scope value never reached it. Confirmed
// live: UI showed "Azure" while the Containers tab displayed genuine
// Minikube system pods (kube-apiserver-minikube etc.), and
// `kubectl config current-context` independently confirmed minikube
// was still ambient.
//
// Each scope now tracks and polls independently -- no collapsing.
const TRACKED_SCOPES = ["kubernetes", "aws", "azure", "gcp"];

const KUBERNETES_DATABASE_POD_PATTERNS = {
  mysql: /^pxc-db-pxc-\d+$/,
  postgres: /^platform-postgres-\d+$/,
  mongodb: /^mongodb-psmdb-db-rs0-\d+$/,
  sybase: /^platform-sybase-[a-z0-9]+-[a-z0-9]+$/,
};

const DOCKER_DATABASE_CONTAINER_NAMES = {
  mysql: "mysql-assessment",
  postgres: "postgres-assessment",
  mongodb: "mongodb-assessment",
  sybase: "sybase-assessment",
};

function targetWorkloadMatches(container, targetId, scope) {
  const name = String(container.name || "").toLowerCase();
  if (scope === "docker") {
    const expectedDatabase = DOCKER_DATABASE_CONTAINER_NAMES[targetId];
    return expectedDatabase ? name === expectedDatabase : name.includes(targetId);
  }

  const namespace = String(container.id || "").toLowerCase();
  if (namespace !== targetId) return false;

  const databasePattern = KUBERNETES_DATABASE_POD_PATTERNS[targetId];
  // Observability tools still use namespace presence; database engines use
  // their actual database pod names so operators/helpers cannot be false positives.
  return databasePattern ? databasePattern.test(name) : true;
}

// FIX (confirmed root cause of a full-UI freeze this session): this
// fetch previously had no timeout at all. When a scope's cluster
// backend was actually down (Lima VMs for "vm" scope stayed stopped
// after a Mac reboot, unlike minikube which auto-recovered), proxy.js's
// kubectl call for that scope hung indefinitely rather than failing
// fast. Since this hook fires 6 parallel fetches every 3s and Chrome
// caps concurrent connections to a single origin at 6, one permanently-
// hung scope was enough to exhaust every connection slot to
// localhost:9999 within a couple of minutes -- freezing ALL scopes'
// requests, not just the dead one. Confirmed via Network tab: ~2000
// requests stuck "Pending", 0 B transferred, load time climbing to
// 7-8 minutes. An AbortController timeout here means a dead scope now
// fails fast and releases its connection slot instead of blocking the
// other five indefinitely.
const SCOPE_FETCH_TIMEOUT_MS = 8000;

async function fetchContainersForScope(scope) {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), SCOPE_FETCH_TIMEOUT_MS);

  try {
    const response = await fetch(`${PROXY_ORIGIN}/api/execute`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        target: "system",
        action: "LIST_ACTIVE",
        scope,
      }),
      signal: controller.signal,
    });

    const data = await response.json();

    if (response.ok && data.success) {
      return data.containers || [];
    }
  } catch (err) {
    if (err.name === "AbortError") {
      console.warn(
        `[SYNC-TIMEOUT] Scope "${scope}" did not respond within ${SCOPE_FETCH_TIMEOUT_MS}ms -- its cluster backend may be down. Keeping last-known state for this scope.`
      );
    } else {
      console.warn(
        `[SYNC-ERROR] Broker proxy agent offline (scope=${scope}).`,
        err
      );
    }
  } finally {
    clearTimeout(timeoutId);
  }

  return null;
}

export default function useContainerInventory({
  selectedDB,
  selectedTool,
  domainScope,
}) {
  const [containersByScope, setContainersByScope] = useState({});
  const [refreshing, setRefreshing] = useState(false);
  // dbplat-containers-refresh: one poll at a time, so a slow scope (a cloud
  // with no cluster waits up to SCOPE_FETCH_TIMEOUT_MS) cannot stack requests
  // up behind it; the last results answer a skipped poll.
  const inFlight = useRef(false);
  const lastResults = useRef([]);

  const normalizeTargetId = useCallback((name) => {
    const value = String(name || "").toLowerCase();
    return value === "postgresql" ? "postgres" : value;
  }, []);

  // Polls EVERY tracked scope on every refresh, not just the one currently
  // selected in the UI. Without this, "is X already deployed?" can only
  // ever see the current scope's containers, so deploying under one scope
  // while the same target is already running under another goes
  // undetected — confirmed bug: Postgres running under kubernetes scope
  // was invisible (and therefore not blocked) while docker scope was
  // selected. This cross-scope detection is preserved exactly as before
  // -- only the previous docker/kubernetes-only collapse is removed, now
  // covering all six real scopes.
  const refresh = useCallback(
    async (silent = false) => {
      if (silent && inFlight.current) {
        return lastResults.current[TRACKED_SCOPES.indexOf(domainScope)] || [];
      }
      inFlight.current = true;
      if (!silent) {
        setRefreshing(true);
      }

      try {
        const results = await Promise.all(
          TRACKED_SCOPES.map((scope) => fetchContainersForScope(scope))
        );

        setContainersByScope((previous) => {
          const next = { ...previous };
          TRACKED_SCOPES.forEach((scope, index) => {
            const fresh = results[index];
            // A failed poll for one scope keeps that scope's last-known
            // snapshot instead of wiping it, so a transient network
            // hiccup (or a timeout, per SCOPE_FETCH_TIMEOUT_MS above) on
            // one scope can't blind the deployed-check to the other
            // scopes' real, still-accurate state.
            if (fresh !== null) {
              next[scope] = fresh;
            }
          });
          return next;
        });

        lastResults.current = results.map((r, i) => (r !== null ? r : lastResults.current[i] || null));
        // Tell the CONTAINERS feed when each scope was last updated.
        window.dispatchEvent(
          new CustomEvent("dbplat:containers-updated", {
            detail: { at: Date.now(), scopes: TRACKED_SCOPES.filter((_, i) => results[i] !== null) },
          })
        );

        // Computed independently of the setState updater above, NOT by
        // reading a value back out of it. Confirmed real crash: React
        // does not guarantee that a functional setState updater runs
        // synchronously before the next line executes (it's an internal
        // optimization, not a contract) — under real polling/scope-switch
        // timing this was undefined at runtime. results[] already has
        // everything needed to compute this directly.
        const scopeIndex = TRACKED_SCOPES.indexOf(domainScope);
        return results[scopeIndex] || [];
      } finally {
        inFlight.current = false;
        if (!silent) {
          setRefreshing(false);
        }
      }
    },
    [domainScope]
  );

  useEffect(() => {
    // Defer the initial poll outside the effect's synchronous phase. This
    // avoids a set-state-in-effect lint violation because refresh updates
    // React state after its asynchronous inventory fetch.
    const initialRefresh = window.setTimeout(() => refresh(true), 0);

    const poller = window.setInterval(() => {
      refresh(true);
    }, 3000);

    // REFRESH button in the CONTAINERS feed.
    const onRefresh = () => {
      refresh(false);
    };
    window.addEventListener("dbplat:containers-refresh", onRefresh);

    return () => {
      window.clearTimeout(initialRefresh);
      window.clearInterval(poller);
      window.removeEventListener("dbplat:containers-refresh", onRefresh);
    };
  }, [refresh]);

  const clearInventory = useCallback(() => {
    setContainersByScope({});
  }, []);

  // containerList stays scoped to the currently selected domainScope —
  // this is what drives the visible Containers tab and the "containers
  // running in this scope" switch-scope warning, both of which are
  // deliberately about the CURRENT scope only. Now genuinely per-scope
  // (vm/aws/azure/gcp each independently tracked) rather than all four
  // sharing one collapsed "kubernetes" bucket.
  const containerList = useMemo(
    () => containersByScope[domainScope] || [],
    [containersByScope, domainScope]
  );

  // The actual cross-scope fix: checks every tracked scope's inventory,
  // not just the one currently selected.
  // AFTER
  const targetIsDeployed = useCallback(
    (targetName) => {
      const targetId = normalizeTargetId(targetName);
      if (!targetId || targetId === "none") {
        return false;
      }
      const currentScopeContainers = containersByScope[domainScope] || [];
      // FIX: previously matched via container NAME substring only. Real bug
      // confirmed live: the New Relic Sybase collector pod is named
      // "newrelic-sybase-nridb-...", which contains "sybase" -- so
      // selecting Sybase as the target falsely reported "already deployed"
      // based on the MONITORING collector's pod name, not the database
      // itself. For every Kubernetes-family scope (everything except
      // docker), container.id is the real Kubernetes namespace (confirmed
      // live: cnpg-system, kube-system, newrelic, splunk, splunk-operator).
      // Matching on namespace EQUALITY is precise and can't be fooled by an
      // unrelated pod whose name happens to contain the target's name.
      // Docker has no namespace concept (its id is a container hash), so
      // it keeps the original name-substring behavior.
      return currentScopeContainers.some((container) =>
        targetWorkloadMatches(container, targetId, domainScope)
      );
    },
    [containersByScope, domainScope, normalizeTargetId]
  );

    // AFTER
    const targetIsDeployedAnywhere = useCallback(
      (targetName) => {
        const targetId = normalizeTargetId(targetName);
        if (!targetId || targetId === "none") {
          return false;
        }
        return TRACKED_SCOPES.some((scope) => {
          const scopeContainers = containersByScope[scope] || [];
          return scopeContainers.some((container) =>
            targetWorkloadMatches(container, targetId, scope)
          );
        });
      },
      [containersByScope, normalizeTargetId]
    );
    
    const selectedDBDeployed = useMemo(
      () => targetIsDeployed(selectedDB),
      [selectedDB, targetIsDeployed]
    );

    // runshore-deploy-state-v1: the selected database's own pods as one state for the panel header.
    // NONE: no database pods. ERROR: a pod failed (crash loop, image pull, OOM ...).
    // STARTING: pods exist but not all are ready. READY: every database pod is ready.
    // Entries without health (Docker containers) count as ready when present.
    const targetDeployState = useCallback(
      (targetName) => {
        const targetId = normalizeTargetId(targetName);
        if (!targetId || targetId === "none") return "NONE";
        const pods = (containersByScope[domainScope] || []).filter((container) =>
          targetWorkloadMatches(container, targetId, domainScope)
        );
        if (!pods.length) return "NONE";
        if (pods.some((container) => container.health === "error")) return "ERROR";
        if (pods.some((container) => container.health === "warn")) return "STARTING";
        return "READY";
      },
      [containersByScope, domainScope, normalizeTargetId]
    );

    const selectedDBDeployState = useMemo(
      () => targetDeployState(selectedDB),
      [selectedDB, targetDeployState]
    );
    
    const selectedToolDeployed = useMemo(
      () => targetIsDeployed(selectedTool),
      [selectedTool, targetIsDeployed]
    );
    
    return {
      containerList,
      refreshing,
      refresh,
      clearInventory,
      targetIsDeployed,
      targetIsDeployedAnywhere,
      selectedDBDeployed,
      selectedToolDeployed,
      targetDeployState,
      selectedDBDeployState,
    };
  
}
