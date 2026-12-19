import React from "react";
import "./OperatorLayout.css";

export default function OperatorLayout({
  left,
  centre,
  right,
}) {
  return (
    <div className="operator-layout">
      <aside className="left-sidebar">
        {left}
      </aside>

      <main className="main-workspace">
        {centre}
      </main>

      <aside className="right-console">
        {right}
      </aside>
    </div>
  );
}
