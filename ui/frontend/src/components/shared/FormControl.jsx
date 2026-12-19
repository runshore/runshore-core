import React from 'react';
import './FormControl.css';

export const SelectControl = ({ label, options, ...props }) => (
  <div className="op-form-group">
    <label className="op-form-group__label">{label}</label>
    <select className="op-form-group__select" {...props}>
      {options.map(opt => <option key={opt.value} value={opt.value}>{opt.label}</option>)}
    </select>
  </div>
);

export const Button = ({ variant = 'primary', children, ...props }) => (
  <button className={`op-btn op-btn--${variant}`} {...props}>
    {children}
  </button>
);

