// runshore-collapse-panels: a panel that can be collapsed to make room, in every workspace.
// Use in place of <section>: the FIRST child is the panel's header and always shows.
// runshore-collapse-end (design: Carbon accordion / Grafana panel headers): every header is ONE line --
// title on the left, its note after it (cut short with "…"), and a chevron button pinned to the
// right edge, so every Expand / Collapse control lines up down the page. Clicking anywhere on the
// header (except its own buttons) toggles too. Everything after the header is hidden while collapsed.
// The state is remembered in this browser per panel id (runshore.collapse.<id>). defaultCollapsed
// sets the first-time state; a parent that must open the panel itself (e.g. Edit) passes collapsed + onToggle.
import { Children, cloneElement, isValidElement, useEffect, useRef } from "react";
import useCollapsed from "./useCollapsed";

const BTN = {
  width: "26px", height: "26px", padding: 0, margin: 0, flex: "0 0 auto", boxSizing: "border-box",
  display: "inline-flex", alignItems: "center", justifyContent: "center",
  background: "#2A2F3B", color: "#C9CED5", border: "1px solid #4A5058", borderRadius: "4px", cursor: "pointer",
};

// CollapseButton: the one Expand / Collapse control used everywhere (a chevron: down = open it, up = close it).
export function CollapseButton({ collapsed, onToggle, label = "this panel" }) {
  return (
    <button
      type="button"
      style={BTN}
      aria-expanded={!collapsed}
      aria-label={collapsed ? `Expand ${label}` : `Collapse ${label}`}
      title={collapsed ? "Expand" : "Collapse"}
      onClick={(event) => { event.stopPropagation(); onToggle(); }}
    >
      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true"
        style={{ transform: collapsed ? "none" : "rotate(180deg)", transition: "transform 120ms ease" }}>
        <path d="M2.5 4.5 L6 8 L9.5 4.5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />
      </svg>
    </button>
  );
}

// A click on the header toggles, unless it landed on one of the header's own controls.
export const headerToggle = (toggle) => (event) => {
  if (event.target.closest && event.target.closest("button, a, input, select, textarea, label")) return;
  toggle();
};

// The header note's plain text, shown on hover when the note is cut short.
const noteText = (nodes) => nodes
  .map((n) => (typeof n === "string" ? n : isValidElement(n) && typeof n.props.children === "string" ? n.props.children : ""))
  .join(" ").trim() || undefined;

// runshore-accordion-group: panels given the same `group` behave like the Apps cards -- one open at a time.
// Opening one closes the others in its group; if several were remembered as open, the first keeps open.
const OPEN_IN_GROUP = {};                  // group -> id of the panel that is open
const GROUP_EVENT = "runshore-accordion";   // detail: { group, id } of the panel just opened

export default function CollapsibleSection({ id, children, defaultCollapsed = false, collapsed: controlled, onToggle, group, centerTitle = false, ...rest }) {
  const [own, setOwn] = useCollapsed(`runshore.collapse.${id}`, defaultCollapsed);
  const collapsed = controlled ?? own;
  const setCollapsed = onToggle ? () => onToggle() : setOwn;
  const [head, ...body] = Children.toArray(children);
  const live = useRef({ collapsed, setCollapsed });
  live.current = { collapsed, setCollapsed };
  useEffect(() => {
    if (!group) return undefined;
    // on first show: an open panel claims the group, unless another panel already holds it
    if (!live.current.collapsed) {
      if (OPEN_IN_GROUP[group] && OPEN_IN_GROUP[group] !== id) live.current.setCollapsed(true);
      else OPEN_IN_GROUP[group] = id;
    }
    const onOpen = (event) => {
      const d = event.detail || {};
      if (d.group === group && d.id !== id && !live.current.collapsed) live.current.setCollapsed(true);
    };
    window.addEventListener(GROUP_EVENT, onOpen);
    return () => {
      window.removeEventListener(GROUP_EVENT, onOpen);
      if (OPEN_IN_GROUP[group] === id) delete OPEN_IN_GROUP[group];
    };
  }, [group, id]);
  const toggle = () => {
    if (group) {
      if (collapsed) { OPEN_IN_GROUP[group] = id; window.dispatchEvent(new CustomEvent(GROUP_EVENT, { detail: { group, id } })); }
      else if (OPEN_IN_GROUP[group] === id) delete OPEN_IN_GROUP[group];
    }
    setCollapsed(!collapsed);
  };
  const button = <CollapseButton collapsed={collapsed} onToggle={toggle} />;
  let top = head;
  if (isValidElement(head)) {
    const kids = Children.toArray(head.props.children);
    const titleKid = isValidElement(kids[0])
      ? cloneElement(kids[0], { style: { ...(kids[0].props.style || {}), margin: 0, width: "auto", textAlign: "left", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" } })
      : kids[0];
    // runshore-center-title: centerTitle puts the title in the middle (a 26px spacer balances the chevron); no note
    top = centerTitle ? cloneElement(head, {
      style: { ...(head.props.style || {}), display: "grid", gridTemplateColumns: "26px minmax(0, 1fr) 26px", alignItems: "center", gap: "10px", cursor: "pointer", userSelect: "none" },
      onClick: headerToggle(toggle),
    },
      <span aria-hidden="true" />,
      <div style={{ minWidth: 0, overflow: "hidden", whiteSpace: "nowrap", textAlign: "center" }}>{isValidElement(titleKid) ? cloneElement(titleKid, { style: { ...(titleKid.props.style || {}), textAlign: "center" } }) : titleKid}</div>,
      button) : cloneElement(head, {
      style: { ...(head.props.style || {}), display: "grid", gridTemplateColumns: "auto minmax(0, 1fr) auto", alignItems: "center", gap: "10px", cursor: "pointer", userSelect: "none" },
      onClick: headerToggle(toggle),
    },
      <div style={{ minWidth: 0, overflow: "hidden", whiteSpace: "nowrap", textAlign: "left" }}>{titleKid}</div>,   // title (left)
      <span title={noteText(kids.slice(1))} style={{ minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", textAlign: "right" }}>{kids.slice(1)}</span>,   // note
      button);                                                                                                    // chevron (right edge)
  }
  return <section {...rest}>{top}{!collapsed && body}</section>;
}
