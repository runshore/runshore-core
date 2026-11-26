import React from "react";

/**
 * LiveLogsModal — the streaming deploy/destroy log viewer. Extracted
 * from App.jsx's inline JSX (original lines 767-792). Every value used
 * here comes directly from useLiveLogs()'s return — liveLogsOpen,
 * liveLogFileRef, liveLogNote, liveLogContent, openLiveLogs,
 * closeLiveLogs — confirmed via full grep, no other dependencies.
 */
export default function LiveLogsModal({
  styles,
  liveLogsOpen,
  liveLogFileRef,
  liveLogNote,
  liveLogContent,
  openLiveLogs,
  closeLiveLogs,
}) {
  if (!liveLogsOpen) {
    return null;
  }

  return (
    <div style={styles.modalOverlay}>
      <div style={{ ...styles.modalWindow, width: '780px', maxWidth: '90vw' }}>
        <div style={{ padding: '14px 16px', borderBottom: '1px solid #313742', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <span style={{ color: '#F9FAFB', fontSize: '13px', fontWeight: 'bold' }}>
            📜 LIVE LOG — {liveLogFileRef.current || '(locating log file...)'}
          </span>
          <div style={{ display: 'flex', gap: '8px' }}>
            <button style={styles.btnRefresh} onClick={() => openLiveLogs('deploy')}>Deploy Log</button>
            <button style={styles.btnRefresh} onClick={() => openLiveLogs('destroy')}>Destroy Log</button>
          </div>
        </div>
        <div style={{ padding: '10px 16px', backgroundColor: '#313742', color: '#A4AAB3', fontSize: '11px', borderBottom: '1px solid #313742' }}>
          Platform-wide orchestrator logs (New Relic, EKS/cluster setup, and other multi-cloud infrastructure steps) — not a specific database's own deploy/backup logs. For a database's own logs, use its VIEW LOGS action instead.
        </div>
        {liveLogNote && (
          <div style={{ padding: '16px', color: '#F59E0B', fontSize: '12px' }}>{liveLogNote}</div>
        )}
        <div style={{ padding: '16px' }}>
          <div style={{ ...styles.terminalBody, height: '420px' }}>
            <pre style={{ ...styles.terminalStream, maxHeight: '100%', whiteSpace: 'pre-wrap', margin: 0 }}>
              {liveLogContent || 'Waiting for output...'}
            </pre>
          </div>
        </div>
        <div style={{ padding: '12px 16px', backgroundColor: '#2A2F3A', borderTop: '1px solid #313742', display: 'flex', justifyContent: 'flex-end' }}>
          <button style={styles.modalBtnAbort} onClick={closeLiveLogs}>Close</button>
        </div>
      </div>
    </div>
  );
}
