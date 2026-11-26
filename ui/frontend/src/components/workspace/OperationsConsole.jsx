import React from 'react';

export default function OperationsConsole({
  platforms,
  selectedDb,
  setSelectedDb,
  dbAction,
  setDbAction,
  observabilityPlatforms,
  selectedObs,
  setSelectedObs,
  obsAction,
  setObsAction,
  handleLifecycleDispatch
}) {
  return (
    <div className="operator-workspace">
      
      {/* CARD 1: DATABASE PIPELINES */}
      <div className="action-section">
        <div>
          <h3>1. Database Infrastructure Core</h3>
          <div className="form-group">
            <label>Target Platform Engine</label>
            <select value={selectedDb} onChange={(e) => setSelectedDb(e.target.value)}>
              <option value="">-- No Engine Registered --</option>
              {platforms.map(p => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          </div>
          <div className="form-group">
            <label>Lifecycle Target Action</label>
            <select value={dbAction} onChange={(e) => setDbAction(e.target.value)}>
              <option value="deploy">Deploy Fresh Instance Space</option>
              <option value="validate">Execute Topology Integrity Check</option>
              <option value="assessment">Run Profiler & Performance Matrix</option>
              <option value="destroy">Purge Cluster Assets</option>
            </select>
          </div>
        </div>
        <button 
          className="action-btn" 
          disabled={!selectedDb}
          style={{ cursor: selectedDb ? 'pointer' : 'not-allowed' }}
          onClick={() => handleLifecycleDispatch('database')}
        >
          Dispatch Database Order
        </button>
      </div>

      {/* CARD 2: OBSERVABILITY SUITE */}
      <div className="action-section">
        <div>
          <h3>2. Observability Fabric Sync</h3>
          <div className="form-group">
            <label>Monitoring Aggregator</label>
            <select value={selectedObs} onChange={(e) => setSelectedObs(e.target.value)}>
              <option value="">-- No Collector Selected --</option>
              {observabilityPlatforms.map(o => <option key={o.id} value={o.id}>{o.name}</option>)}
            </select>
          </div>
          <div className="form-group">
            <label>Fabric Action Plan</label>
            <select value={obsAction} onChange={(e) => setObsAction(e.target.value)}>
              <option value="deploy">Build Telemetry Agent Stack</option>
              <option value="register">Inject Platform Mesh Binding Network</option>
              <option value="validate">Audit Collector Pipeline Streams</option>
              <option value="unregister">Sever Inter-Platform Node Access</option>
            </select>
          </div>
        </div>
        <button 
          className="action-btn" 
          disabled={!selectedObs} 
          style={{ background: '#3B82F6', cursor: selectedObs ? 'pointer' : 'not-allowed' }}
          onClick={() => handleLifecycleDispatch('observability')}
        >
          Dispatch Telemetry Action
        </button>
      </div>

    </div>
  );
}
