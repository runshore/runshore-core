import React, { useEffect, useState } from "react";
import { inspectContainer } from "../services/platformApi";

// docker is the only scope with a genuinely different container shape
// (real container IDs, no namespace). Every other provider --
// kubernetes, aws (EKS), azure (AKS), gcp (GKE) -- is
// Kubernetes-backed and shares the exact same pod/namespace shape.
// Was a per-scope lookup with "multicloud" as its own entry, identical
// to "kubernetes"; generalizes correctly to the 4 new providers instead
// of needing a 5th/6th/7th near-duplicate entry.
const DOCKER_CONFIG = {
  columnLabel: "RUNTIME CONTAINER",
  emptyLabel: "environment containers",
  showNamespace: false,
};

const KUBERNETES_LIKE_CONFIG = {
  columnLabel: "POD",
  emptyLabel: "pods",
  showNamespace: true,
};

// Pod health (from the proxy's LIST_ACTIVE: ready, restarts, reason, health).
// Phase alone hides crash loops, so colour by derived health instead.
// Entries without a "health" field (e.g. Docker) render unchanged.
const HEALTH_COLORS = { error: "#EF4444", warn: "#F59E0B" };
const HEALTH_RANK = { error: 0, warn: 1 };

// One column grid shared by the header and every row, so STATUS, NAMESPACE
// and POD line up whatever their lengths. The last column is a fixed width for
// the Inspect button, so "Inspecting..." does not shift a row. Long values are
// shortened with an ellipsis; the full text is in the hover tooltip.
const GRID_COLUMNS = {
  withNamespace: "minmax(150px, 24%) minmax(130px, 22%) minmax(0, 1fr) 84px",
  withoutNamespace: "minmax(150px, 24%) minmax(0, 1fr) 84px",
};
const cell = { minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" };

function byHealth(a, b) {
  const ra = HEALTH_RANK[a.health] ?? 2;
  const rb = HEALTH_RANK[b.health] ?? 2;
  return ra - rb;
}

function HealthSummary({ containerList }) {
  const tracked = containerList.filter((c) => c.health);
  if (tracked.length === 0) {
    return null;
  }
  const unhealthy = tracked.filter(
    (c) => c.health === "error" || c.health === "warn"
  );
  const hasError = unhealthy.some((c) => c.health === "error");
  const color =
    unhealthy.length === 0 ? "#10B981" : hasError ? "#EF4444" : "#F59E0B";
  const text =
    unhealthy.length === 0
      ? `All pods healthy (${tracked.length})`
      : `${unhealthy.length} unhealthy: ` +
        unhealthy
          .slice(0, 5)
          .map(
            (c) =>
              `${c.id}/${c.name} (${
                c.reason || (c.health === "warn" ? "not ready" : "error")
              })`
          )
          .join(", ") +
        (unhealthy.length > 5 ? ` +${unhealthy.length - 5} more` : "");

  return (
    <div
      style={{
        color,
        fontSize: "11px",
        fontWeight: 700,
        padding: "6px 0 10px",
        fontFamily:
          '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
      }}
    >
      {unhealthy.length === 0 ? "✓ " : "⚠ "}
      {text}
    </div>
  );
}

function ContainerRow({
  styles,
  container,
  showNamespace,
  domainScope,
  onInspect,
  inspecting,
}) {
  const statusText =
    `${container.status}${container.ready ? ` ${container.ready}` : ""}` +
    (container.health && container.health !== "ok"
      ? ` ${container.reason || "not ready"} ↻${container.restarts ?? 0}`
      : "");
  return (
    <div
      style={{
        ...styles.containerLogBlock,
        display: "grid",
        gridTemplateColumns: showNamespace ? GRID_COLUMNS.withNamespace : GRID_COLUMNS.withoutNamespace,
        alignItems: "center",
        columnGap: "12px",
      }}
    >
      <span
        style={{
          ...cell,
          color: HEALTH_COLORS[container.health],
          fontWeight: HEALTH_COLORS[container.health] ? 700 : undefined,
        }}
        title={
          container.health && container.health !== "ok"
            ? `${container.reason || "not ready"} -- ready ${container.ready || "?"}, restarts ${container.restarts ?? 0}`
            : statusText
        }
      >
        {statusText}
      </span>

      {showNamespace && (
        <span
          title={container.id}
          style={{
            ...cell,
            color: "#A4AAB3",
          }}
        >
          {container.id}
        </span>
      )}

      {/* Pod / container name. The row is a grid (GRID_COLUMNS) shared with
          the header, so this column starts at the same place on every row.
          Earlier flex layouts either ran a long pod name into its namespace
          (splunk-operator-controller-manager-59d8... next to
          splunk-operator) or left NAMESPACE and POD out of line with the
          header. A long name is shortened with an ellipsis; the full name
          is in the hover tooltip. */}
      <span
        title={container.name}
        style={{
          color: container.name.includes("pmm")
            ? "#3B82F6"
            : "#10B981",
          ...cell,
        }}
      >
        {container.name}
      </span>

      <button
        type="button"
        onClick={() => onInspect(container)}
        disabled={inspecting}
        style={{
          background: "#313742",
          border: "1px solid #313742",
          color: "#A4AAB3",
          padding: "3px 8px",
          cursor: inspecting ? "default" : "pointer",
          fontFamily: "inherit",
          fontSize: "10px",
          opacity: inspecting ? 0.6 : 1,
          justifySelf: "end",
          whiteSpace: "nowrap",
        }}
      >
        {inspecting ? "Inspecting..." : "Inspect"}
      </button>
    </div>
  );
}

// Feed toolbar: when the list was last updated, and REFRESH. Talks to
// useContainerInventory through two window events (no prop threading):
//   dbplat:containers-refresh  -> the hook polls now
//   dbplat:containers-updated  -> the hook finished a poll ({ at, scopes })
const STALE_AFTER_MS = 15000;

function FeedToolbar({ domainScope }) {
  const [updatedAt, setUpdatedAt] = useState(null);
  const [busy, setBusy] = useState(false);
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    const onUpdated = (event) => {
      const detail = event.detail || {};
      if (Array.isArray(detail.scopes) && detail.scopes.includes(domainScope)) {
        setUpdatedAt(detail.at);
        setBusy(false);
      }
    };
    window.addEventListener("dbplat:containers-updated", onUpdated);
    const tick = setInterval(() => setNow(Date.now()), 1000);
    return () => {
      window.removeEventListener("dbplat:containers-updated", onUpdated);
      clearInterval(tick);
    };
  }, [domainScope]);

  const refreshNow = () => {
    setBusy(true);
    window.dispatchEvent(new CustomEvent("dbplat:containers-refresh"));
    setTimeout(() => setBusy(false), 10000);
  };

  const age = updatedAt ? Math.max(0, Math.round((now - updatedAt) / 1000)) : null;
  const stale = updatedAt !== null && now - updatedAt > STALE_AFTER_MS;
  const label =
    updatedAt === null
      ? "waiting for the first update..."
      : stale
        ? `last update ${age}s ago -- cluster slow or unreachable`
        : `updated ${new Date(updatedAt).toLocaleTimeString()} · every 3s`;

  return (
    <div
      style={{
        display: "flex",
        justifyContent: "flex-end",
        alignItems: "center",
        gap: "10px",
        marginBottom: "8px",
        fontSize: "10px",
        fontFamily: "var(--font-sans)",
      }}
    >
      <span style={{ color: stale ? "#F59E0B" : "#767E89" }}>{label}</span>
      <button
        type="button"
        onClick={refreshNow}
        disabled={busy}
        title="Reload the container list now"
        style={{
          background: "#313742",
          border: "1px solid #464E58",
          color: busy ? "#767E89" : "#93C5FD",
          padding: "3px 10px",
          cursor: busy ? "default" : "pointer",
          fontFamily: "inherit",
          fontSize: "10px",
          letterSpacing: "0.05em",
        }}
      >
        {busy ? "Refreshing..." : "↻ Refresh"}
      </button>
    </div>
  );
}

export default function ContainersTab({
  styles,
  domainScope,
  containerList,
  setActiveLogContext,
  setActiveTab,
}) {
  const config =
    domainScope === "docker" ? DOCKER_CONFIG : KUBERNETES_LIKE_CONFIG;

  // Tracks which single row is currently being inspected (by id+name,
  // matching the row's own React key) so only that row's button shows
  // "INSPECTING..." rather than disabling the whole list.
  const [inspectingKey, setInspectingKey] = useState(null);

  const handleInspect = async (container) => {
    const key = `${container.id}-${container.name}`;
    setInspectingKey(key);

    try {
      // For docker scope, container.id is the real container ID. For
      // every other (Kubernetes-backed) scope, container.id is actually
      // the namespace (see proxy.js's LIST_ACTIVE kubectl branch) and
      // container.name is the pod name — inspectContainer's `target`/
      // `namespace` args line up with that same convention.
      const isKubernetesLike = domainScope !== "docker";

      const data = await inspectContainer({
        target: isKubernetesLike ? container.name : container.id,
        namespace: isKubernetesLike ? container.id : undefined,
        scope: domainScope,
      });

      setActiveLogContext({
        type: "INSPECT",
        name: container.name,
        action: "INSPECT",
        logStream: data.output || "No inspect output returned.",
      });
    } catch (error) {
      const message =
        error instanceof Error ? error.message : String(error);

      setActiveLogContext({
        type: "INSPECT",
        name: container.name,
        action: "INSPECT",
        logStream: `[INSPECT ERROR] ${message}`,
      });
    } finally {
      setInspectingKey(null);
      setActiveTab("ACTIVITY");
    }
  };

  return (
    <>
      <FeedToolbar domainScope={domainScope} />
      <div
        style={{
          color: "#A4AAB3",
          borderBottom: "1px solid #313742",
          paddingBottom: "4px",
          marginBottom: "8px",
          fontSize: "10px",
          fontFamily: "var(--font-sans)",
          display: "grid",
          gridTemplateColumns: config.showNamespace ? GRID_COLUMNS.withNamespace : GRID_COLUMNS.withoutNamespace,
          columnGap: "12px",
        }}
      >
        <span>STATUS</span>

        {config.showNamespace && (
          <span>NAMESPACE</span>
        )}

        <span>{config.columnLabel}</span>
        <span aria-hidden="true" />
      </div>

      <HealthSummary containerList={containerList} />

      {containerList.length === 0 ? (
        <div
          style={{
            color: "#EF4444",
            textAlign: "center",
            paddingTop: "20px",
            fontFamily:
              '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
          }}
        >
          [WARN] No active {config.emptyLabel} discovered.
        </div>
      ) : (
        [...containerList].sort(byHealth).map((container) => (
          <ContainerRow
            key={`${container.id}-${container.name}`}
            styles={styles}
            container={container}
            showNamespace={config.showNamespace}
            domainScope={domainScope}
            onInspect={handleInspect}
            inspecting={
              inspectingKey === `${container.id}-${container.name}`
            }
          />
        ))
      )}
    </>
  );
}
