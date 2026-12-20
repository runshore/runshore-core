// A click on a panel header toggles it, unless the click landed on one of the header's own controls.
export const headerToggle = (toggle) => (event) => {
  if (event.target.closest && event.target.closest("button, a, input, select, textarea, label")) return;
  toggle();
};
