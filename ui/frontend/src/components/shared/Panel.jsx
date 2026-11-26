import React from 'react';
import './Panel.css';

export const Panel = ({ title, actions, children, statusClass = "" }) => {
  return (
    <section className={`op-panel ${statusClass}`}>
      <div className="op-panel__header">
        <h2 className="op-panel__title">{title}</h2>
        {actions && <div className="op-panel__actions">{actions}</div>}
      </div>
      <div className="op-panel__body">
        {children}
      </div>
    </section>
  );
};

