// runshore-depth: the WORKSPACE menu's depth is the template for every workspace.
// The menu (left) sets the height of the row. The content beside it (.rs-depth-area) adds no height of
// its own: its content sits in an absolutely placed box (.rs-depth-fill) of exactly that height, so every
// column ends level with the bottom of the menu. Column grids (.rs-cols) stretch each column to that depth
// and the LAST panel in a column grows to fill it; a column whose content is taller scrolls inside itself.
export const DEPTH_CSS = `
.rs-depth-area { position: relative; flex: 1 1 0; min-width: 0; min-height: calc(100svh - 230px); }
.rs-depth-fill { position: absolute; inset: 0; overflow-y: auto; display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.rs-depth-fill > :last-child:not(style) { flex: 1 1 auto; }
.rs-depth-stack > :last-child:not(style) { flex: 1 1 auto; }
.rs-cols { align-items: stretch !important; grid-template-rows: minmax(0, 1fr); min-height: 0; }
.rs-cols > :not(style) { display: flex; flex-direction: column; min-height: 0; overflow-y: auto; }
.rs-cols > :not(style) > :last-child:not(style) { flex: 1 1 auto; }
`;
