#!/usr/bin/env python3
"""cdb-appurl-v1: an optional Application URL on each customer database (Customer, Inhouse, Demo records),
opened in a new browser tab from the App button next to Info. RunShore never calls the URL itself.
Usage: python3 edits.py <repo-root>. Each edit: skipped if already applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
T = "runshore-cdb-appurl-v1"

def edit(rel, label, old, new):
    p = root / rel; t = p.read_text()
    if new in t:
        out.append(f"  SKIP  {rel}: {label} already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: {label}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel}: {label}")

S = "ui/backend/routes/observe_customer_databases_store.go"
H = "ui/backend/routes/observe_customer_databases.go"
F = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"

# ---- backend ----
edit(S, "field", '\tEnvironment string `json:"environment,omitempty"`\n}',
     '\tEnvironment string `json:"environment,omitempty"`\n'
     f'\t// AppURL: the customer\'s application address, optional ({T}). RunShore only opens it in a browser tab.\n'
     '\tAppURL string `json:"appUrl,omitempty"`\n}')
edit(S, "import", '\t"fmt"\n\t"os"\n', '\t"fmt"\n\t"net/url"\n\t"os"\n')
edit(S, "validate", '\t\treturn "Enter the customer name (up to 60 characters)."\n\t}\n',
     '\t\treturn "Enter the customer name (up to 60 characters)."\n\t}\n'
     f'\tif problem := validateCustomerAppURL(in.AppURL); problem != "" {{ // {T}\n\t\treturn problem\n\t}}\n')
edit(S, "edit field", '\tPassword    string `json:"password"`\n}',
     f'\tPassword    string `json:"password"`\n\tAppURL      string `json:"appUrl"` // {T}\n}}')
edit(S, "edit apply", '\tin.Environment = strings.TrimSpace(e.Environment)\n',
     f'\tin.Environment = strings.TrimSpace(e.Environment)\n\tin.AppURL = strings.TrimSpace(e.AppURL) // {T}\n')
p = root / S; t = p.read_text()
if "func validateCustomerAppURL" in t:
    out.append(f"  SKIP  {S}: validator already applied")
else:
    p.write_text(t.rstrip("\n") + f'''

// {T}: the customer's application address is optional. When given it must be a plain http or https
// address with a host and no user name or password in it; RunShore only opens it in a new browser tab.
func validateCustomerAppURL(s string) string {{
	if s == "" {{
		return ""
	}}
	u, err := url.Parse(s)
	if len(s) > 300 || err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil ||
		strings.ContainsAny(s, " \\"'<>`") {{
		return "Application URL: an http:// or https:// address, for example http://192.0.2.10:8080 (up to 300 characters, no user name or password in it)."
	}}
	return ""
}}
'''); out.append(f"  OK    {S}: validator")
edit(H, "add trim", '\tin.Environment = strings.TrimSpace(in.Environment)\n',
     f'\tin.Environment = strings.TrimSpace(in.Environment)\n\tin.AppURL = strings.TrimSpace(in.AppURL) // {T}\n')

# ---- frontend ----
edit(F, "empty form", 'const EMPTY_FORM = {\n  customer: "",\n',
     f'const EMPTY_FORM = {{\n  appUrl: "", // {T}\n  customer: "",\n')
edit(F, "edit fill", 'setForm({ customer: db.customer, name: db.name,',
     'setForm({ appUrl: db.appUrl || "", customer: db.customer, name: db.name,')
edit(F, "edit send", 'await editCustomerDatabase(editing, { customer: form.customer,',
     'await editCustomerDatabase(editing, { appUrl: form.appUrl || "", customer: form.customer,')
pw = '<label style={label}>Password<input style={styles?.formSelect} type="password" value={form.password} onChange={update("password")} autoComplete="new-password" placeholder={editing ? "leave empty to keep the current password" : ""} /></label>\n'
edit(F, "form field", pw, pw +
     '                <label style={label}>Application URL (optional: the customer\'s app, opened from App next to Info)'
     '<input style={styles?.formSelect} value={form.appUrl || ""} onChange={update("appUrl")} autoComplete="off" '
     'placeholder="for example http://192.0.2.10:8080" /></label>\n')
edit(F, "info row", '    ["Last checked", db.lastChecked || "-"],\n  ];',
     '    ...(db.appUrl ? [["Application", db.appUrl]] : []),\n    ["Last checked", db.lastChecked || "-"],\n  ];')
edit(F, "app button",
     '        style={open ? { ...btn, borderColor: "#79B8FF", color: "#79B8FF" } : btn}>Info</button>\n    );\n  };\n',
     '        style={open ? { ...btn, borderColor: "#79B8FF", color: "#79B8FF" } : btn}>Info</button>\n    );\n  };\n'
     f'  // {T}: the customer\'s application, in a new tab (RunShore never calls it)\n'
     '  const appButton = (db) => db.appUrl ? (\n'
     '    <button type="button" style={{ ...btn, marginLeft: "4px" }} title={`Open ${db.appUrl} in a new tab`} aria-label={`Open the application of ${db.name}`}\n'
     '      onClick={() => window.open(db.appUrl, "_blank", "noopener,noreferrer")}>App</button>\n'
     '  ) : null;\n')
edit(F, "app in row", '{infoButton(db)}</td>', '{infoButton(db)}{appButton(db)}</td>')
print("\n".join(out)); print("EDITS=OK")
