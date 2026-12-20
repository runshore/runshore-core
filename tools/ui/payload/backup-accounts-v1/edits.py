#!/usr/bin/env python3
"""backup-accounts-v1: scripts/customer_site.sh gets stage backup-accounts (scripts/install/backup_accounts.sh),
also run last by setup. Usage: python3 edits.py <customer-app repo>."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
F = "scripts/customer_site.sh"; p = root / F; t = p.read_text()
def edit(label, old, new):
    global t
    if new in t: out.append(f"  SKIP  {label} already applied"); return
    n = t.count(old)
    if n != 1: print(f"  FAIL  {F}: {label}: anchor found {n} times"); sys.exit(1)
    t = t.replace(old, new); out.append(f"  OK    {label}")
edit("stage list in the header",
     "#   stages: postgres-django | mysql-wordpress | mongodb | idurar   (install, verify; same installers for both targets)",
     "#   stages: postgres-django | mysql-wordpress | mongodb | idurar | backup-accounts   (install; same installers for both targets)\n"
     "#   backup-accounts (backup-accounts-v1): a read-only runshore_backup account per running engine, password kept in\n"
     "#   ~/.runshore-customer/<engine>-backup.env (never shown); no service restarted")
edit("stage script",
     "        idurar) script=scripts/install/idurar.sh ;;\n        *) die \"unknown stage '$stage' (supported: postgres-django, mysql-wordpress, mongodb, idurar)\" ;;",
     "        idurar) script=scripts/install/idurar.sh ;;\n        backup-accounts) script=scripts/install/backup_accounts.sh ;;   # backup-accounts-v1\n"
     "        *) die \"unknown stage '$stage' (supported: postgres-django, mysql-wordpress, mongodb, idurar, backup-accounts)\" ;;")
edit("stage result line",
     "(bootstrap credentials file: ~/.runshore-customer/idurar-admin.env; password is not printed)\" ;;\n",
     "(bootstrap credentials file: ~/.runshore-customer/idurar-admin.env; password is not printed)\" ;;\n"
     "            backup-accounts) echo \"  STAGE $stage: PASS -- runshore_backup on each running engine; passwords in ~/.runshore-customer/<engine>-backup.env (not printed)\" ;;\n")
edit("setup runs it last",
     "setup) do_distro; for _s in postgres-django mysql-wordpress mongodb idurar; do do_install \"$_s\"; done ;;   # customer-vm-v1: all four stages",
     "setup) do_distro; for _s in postgres-django mysql-wordpress mongodb idurar backup-accounts; do do_install \"$_s\"; done ;;   # customer-vm-v1; backup-accounts-v1")
edit("usage",
     "install <postgres-django|mysql-wordpress|mongodb|idurar> |",
     "install <postgres-django|mysql-wordpress|mongodb|idurar|backup-accounts> |")
p.write_text(t); print("\n".join(out))
