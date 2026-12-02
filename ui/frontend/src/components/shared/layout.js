// runshore-layout: the widths every workspace lines up on.
//
// SIDE_COLUMN: the two button rows on the right (Connect ... Reset Stack, PLATFORM). 470px is the
// narrowest at which every PLATFORM label fits (Reset Stack 70px + 2 x 8px padding in a fifth of the row).
export const SIDE_COLUMN = 470;
//
// SIDE_WIDTH: the workspace menu (left panel) in CUSTOMER, INHOUSE and DEMO, and the WORKSPACE
// buttons (CUSTOMER | INHOUSE | DEMO) above it. Both rows start 11px in and leave a 24px gap,
// so the menu ends under DEMO and the page content starts under SCOPE.
export const SIDE_WIDTH = 270;   // runshore-narrow: was 320 (titles no longer in capitals)   // the same as RIGHT_COLUMN: both sides of the page match

// PLATFORM_WIDTH: the PLATFORM button row (Deploy ... Destroy) and the top row above it
// (Connect ... Reset Stack) -- and the right-hand column of CUSTOMER and INHOUSE, so that
// column starts under Deploy and ends under Destroy.
// runshore-platform-narrow: each of the 5 columns is as wide as its own two labels (12px text + 2 x 8px
// padding + border), not all as wide as "Reset Stack": Connect/Deploy | Verify | Restart (Administration
// spans these two) | Disk Space/Shutdown | Reset Stack/Destroy. Both rows use these, so they still line up.
export const PLATFORM_COLUMNS = [68, 54, 60, 84, 88];
export const PLATFORM_GRID = PLATFORM_COLUMNS.map((w) => `${w}px`).join(" ");
export const PLATFORM_WIDTH = PLATFORM_COLUMNS.reduce((a, b) => a + b, 0) + 4 * 6;   // 378px (was SIDE_COLUMN, 470)

// RIGHT_COLUMN: the right-hand column of CUSTOMER and INHOUSE (form, registration, status) -- the same
// width as DEMO's Platform status column at its widest; right-aligned, ending under Destroy.
export const RIGHT_COLUMN = 320;

// runshore-two-columns: CUSTOMER and INHOUSE -- the databases in the centre (under SCOPE, the rest
// of the width), and the right-hand column: the form (Add database / Dump import), registration,
// then status.
// runshore-align-right-all (v3a): the right-hand column is PLATFORM_WIDTH wide on every CUSTOMER and INHOUSE
// page (Databases already was; Import used RIGHT_COLUMN and started 58px right of Deploy).
export const TWO_COLUMNS = `minmax(0, 1fr) ${PLATFORM_WIDTH}px`;

// runshore-three-columns: DEMO -- left = Database / Observability, centre = the databases,
// right = Platform status.
// LEFT_COLUMN: DEMO's Database / Observability panels (narrow: a dropdown and two buttons each).
export const LEFT_COLUMN = 225;   // runshore-narrow: was 240 (225 keeps "NOT REGISTERED +" on one line)
export const THREE_COLUMNS = `${LEFT_COLUMN}px minmax(0, 1fr) minmax(260px, ${RIGHT_COLUMN}px)`;
