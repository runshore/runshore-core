// runshore-panel-select: a dropdown that always opens DIRECTLY BELOW its box, the box's width,
// inside its panel. (A native <select> on macOS opens with the ticked item over the box, so a
// ticked last option -- e.g. SYBASE -- makes the list grow upwards over the panel header.)
// Drop-in for the panels' <select>: onChange receives { target: { value } } like a select's event.
// Keyboard: Enter / Space / Down open; Up / Down move; Enter picks; Escape or Tab closes.
import { useEffect, useRef, useState } from "react";

// The list is position:fixed under the box, so a panel's overflow:hidden cannot clip it.
const LIST = {
  position: "fixed", zIndex: 1000,
  margin: 0, padding: "4px 0", listStyle: "none", maxHeight: "260px", overflowY: "auto",
  background: "#1F2530", border: "1px solid #4A5058", borderRadius: "4px",
  boxShadow: "0 8px 22px rgba(0, 0, 0, 0.45)",
};

export default function PanelSelect({ id, ariaLabel, value, onChange, options, style }) {
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const [place, setPlace] = useState(null);
  const wrap = useRef(null);
  const box = useRef(null);
  const current = options.find((o) => o.value === value) || options[0];

  useEffect(() => {
    if (!open) return undefined;
    const away = (event) => { if (wrap.current && !wrap.current.contains(event.target)) setOpen(false); };
    const close = () => setOpen(false);
    document.addEventListener("mousedown", away);
    window.addEventListener("resize", close);
    window.addEventListener("scroll", close, true);
    return () => {
      document.removeEventListener("mousedown", away);
      window.removeEventListener("resize", close);
      window.removeEventListener("scroll", close, true);
    };
  }, [open]);

  const show = () => {
    const r = box.current ? box.current.getBoundingClientRect() : null;
    if (r) setPlace({ top: r.bottom + 2, left: r.left, width: r.width });
    setActive(Math.max(0, options.findIndex((o) => o.value === value)));
    setOpen(true);
  };
  const pick = (option) => {
    if (!option || option.disabled) return;
    setOpen(false);
    if (option.value !== value) onChange({ target: { value: option.value } });
  };
  const step = (dir) => {
    let i = active;
    for (let n = 0; n < options.length; n += 1) {
      i = (i + dir + options.length) % options.length;
      if (!options[i].disabled) { setActive(i); return; }
    }
  };
  const onKeyDown = (event) => {
    if (!open) {
      if (["Enter", " ", "ArrowDown"].includes(event.key)) { event.preventDefault(); show(); }
      return;
    }
    if (event.key === "ArrowDown") { event.preventDefault(); step(1); }
    else if (event.key === "ArrowUp") { event.preventDefault(); step(-1); }
    else if (event.key === "Enter" || event.key === " ") { event.preventDefault(); pick(options[active]); }
    else if (event.key === "Escape" || event.key === "Tab") setOpen(false);
  };

  return (
    <div ref={wrap} style={{ position: "relative", width: "100%", minWidth: 0 }}>
      <div
        ref={box}
        id={id}
        role="combobox"
        tabIndex={0}
        aria-label={ariaLabel}
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={`${id}-list`}
        onClick={() => (open ? setOpen(false) : show())}
        onKeyDown={onKeyDown}
        style={{ ...style, display: "flex", alignItems: "center", justifyContent: "space-between", gap: "8px", userSelect: "none" }}
      >
        <span style={{ overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{current ? current.label : ""}</span>
        <span aria-hidden="true" style={{ flex: "0 0 auto", fontSize: "10px", color: "#A4AAB3" }}>{open ? "▴" : "▾"}</span>
      </div>
      {open && place && (
        <ul id={`${id}-list`} role="listbox" aria-label={ariaLabel} style={{ ...LIST, ...place }}>
          {options.map((option, i) => {
            const selected = option.value === value;
            return (
              <li
                key={option.value}
                role="option"
                aria-selected={selected}
                aria-disabled={option.disabled || undefined}
                title={option.title}
                onMouseEnter={() => setActive(i)}
                onMouseDown={(event) => event.preventDefault()}
                onClick={() => pick(option)}
                style={{
                  padding: "7px 10px", fontSize: "11px", whiteSpace: "nowrap",
                  display: "flex", alignItems: "center", gap: "8px",
                  color: option.disabled ? "#6B7280" : "#EBEEF1",
                  cursor: option.disabled ? "not-allowed" : "pointer",
                  background: selected ? "#2E4A66" : i === active && !option.disabled ? "#2A3240" : "transparent",
                }}
              >
                <span style={{ width: "12px", flex: "0 0 auto", color: "#93C5FD" }}>{selected ? "✓" : ""}</span>
                {option.label}
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
