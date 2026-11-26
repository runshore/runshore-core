import React from 'react';
import './ConsoleStream.css';

export const ConsoleStream = ({ logs, statusText }) => {
  return (
    <div className="op-console">
      <div className="op-console__stream">
        {logs.map((log, i) => (
          <div key={i} className="op-console__line">
            <span className="op-console__timestamp">[{log.time}]</span> {log.message}
          </div>
        ))}
      </div>
      <div className="op-console__footer">
        Pipeline Status: <span className="op-console__status-indicator">{statusText}</span>
      </div>
    </div>
  );
};

