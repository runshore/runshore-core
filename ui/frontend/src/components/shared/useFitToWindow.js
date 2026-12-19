// runshore-fit-window: keep a box's bottom edge inside the browser window. The box gets a max-height of
// "window height - where the box starts on the page - margin" and scrolls inside when its content is
// taller. Recomputed when the window is resized and when the page above it changes height (a panel
// collapsed or expanded), so it always ends just above the bottom of the screen.
import { useLayoutEffect, useState } from "react";

export default function useFitToWindow(ref, margin = 16, minHeight = 120) {
  const [maxHeight, setMaxHeight] = useState(undefined);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return undefined;
    const update = () => {
      const top = el.getBoundingClientRect().top + window.scrollY;   // position on the page, not the viewport
      setMaxHeight(Math.max(minHeight, Math.floor(window.innerHeight - top - margin)));
    };
    update();
    window.addEventListener("resize", update);
    const ro = typeof ResizeObserver === "function" ? new ResizeObserver(update) : null;
    if (ro) {
      ro.observe(document.body);
      // the column this box sits in and every panel in it: a panel above collapsing moves the box up
      // without changing the page's or the box's own size, so watch them too.
      const column = el.parentElement && el.parentElement.parentElement;
      if (column) { ro.observe(column); Array.from(column.children).forEach((child) => ro.observe(child)); }
    }
    return () => { window.removeEventListener("resize", update); if (ro) ro.disconnect(); };
  }, [ref, margin, minHeight]);
  return maxHeight;
}
