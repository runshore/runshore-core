// runshore-collapse-panels: a panel's collapsed state, remembered in this browser (per panel key).
// Storage is a convenience only: if the browser refuses it, the panel simply starts expanded.
import { useState } from "react";

export default function useCollapsed(key, initial = false) {
  const [collapsed, setState] = useState(() => {
    try { const v = window.localStorage.getItem(key); return v === null ? initial : v === "1"; } catch { return initial; }
  });
  const setCollapsed = (value) => {
    setState(value);
    try { window.localStorage.setItem(key, value ? "1" : "0"); } catch { /* storage unavailable */ }
  };
  return [collapsed, setCollapsed];
}
