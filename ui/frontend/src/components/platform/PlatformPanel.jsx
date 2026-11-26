import React from "react";

export default function PlatformPanel({
  onDiscover,
  onStart,
  onStop,
  onReset,
  onDestroy,
}) {
  return (
    <section className="panel">
      <header className="panel-title">
        PLATFORM
      </header>

      <div className="panel-actions">
        <button type="button" onClick={onDiscover}>
          Discover
        </button>

        <button type="button" onClick={onStart}>
          Start
        </button>

        <button type="button" onClick={onStop}>
          Stop
        </button>

        <button type="button" onClick={onReset}>
          Reset
        </button>

        <button type="button" onClick={onDestroy}>
          Destroy
        </button>
      </div>
    </section>
  );
}
