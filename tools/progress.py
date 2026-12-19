#!/usr/bin/env python3
"""
progress.py

Interactive completion-matrix filler for the platform-orchestration
project. Tracks status (pass/fail/partial/untested) across three axes:
category (deploy, backup_pitr, observability_pmm, observability_newrelic)
x database (mongodb, mysql, postgres, sybase) x scope (docker, kubernetes,
vm, aws, azure, gcp).

Usage:
    python3 progress.py

State is stored in completion_matrix.json, in the same directory as this
script by default. Every edit is saved immediately -- safe to Ctrl+C at
any time without losing prior entries.

No third-party dependencies -- standard library only, so it runs
anywhere Python 3 does without a pip install step.
"""

import json
import os
import sys

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_FILE = os.path.join(SCRIPT_DIR, "completion_matrix.json")

STATUS_SYMBOLS = {
    "pass": "\033[92m✅ PASS\033[0m",
    "fail": "\033[91m❌ FAIL\033[0m",
    "partial": "\033[93m⚠️  PARTIAL\033[0m",
    "untested": "\033[90m❓ UNTESTED\033[0m",
}

STATUS_SHORT = {
    "pass": "\033[92m✅\033[0m",
    "fail": "\033[91m❌\033[0m",
    "partial": "\033[93m⚠️\033[0m",
    "untested": "\033[90m❓\033[0m",
}

STATUS_KEYS = {
    "p": "pass",
    "f": "fail",
    "a": "partial",  # 'a' for pArtial -- 'p' is taken by pass
    "u": "untested",
}


def load_data():
    if not os.path.exists(DATA_FILE):
        print(f"[ERROR] {DATA_FILE} not found.")
        print("        Make sure completion_matrix.json is in the same directory as progress.py.")
        sys.exit(1)
    with open(DATA_FILE) as f:
        return json.load(f)


def save_data(data):
    tmp_path = DATA_FILE + ".tmp"
    with open(tmp_path, "w") as f:
        json.dump(data, f, indent=2)
    os.replace(tmp_path, DATA_FILE)  # atomic on the same filesystem


def clear_screen():
    os.system("cls" if os.name == "nt" else "clear")


def print_matrix(data, category_key):
    cat = data["categories"][category_key]
    scopes = data["scopes"]

    clear_screen()
    print(f"=== {cat['label']} ===\n")

    col_width = 10
    header = "DATABASE".ljust(12) + "".join(s[:9].upper().ljust(col_width) for s in scopes)
    print(header)
    print("-" * len(header))

    for db, statuses in cat["databases"].items():
        row = db.ljust(12)
        for scope in scopes:
            status = statuses.get(scope, "untested")
            row += STATUS_SHORT[status].ljust(col_width + 8)  # +8 for ANSI code width
        print(row)

    print()
    counts = {"pass": 0, "fail": 0, "partial": 0, "untested": 0}
    for statuses in cat["databases"].values():
        for status in statuses.values():
            counts[status] = counts.get(status, 0) + 1
    total = sum(counts.values())
    print(f"Summary: {counts['pass']} pass, {counts['fail']} fail, "
          f"{counts['partial']} partial, {counts['untested']} untested  "
          f"({total} cells total)")
    print()


def choose_from_list(prompt, options):
    for i, opt in enumerate(options, 1):
        print(f"  {i}) {opt}")
    print(f"  0) Back")
    while True:
        choice = input(f"{prompt}: ").strip()
        if choice == "0":
            return None
        if choice.isdigit() and 1 <= int(choice) <= len(options):
            return options[int(choice) - 1]
        print("  Invalid choice, try again.")


def edit_cell(data, category_key):
    cat = data["categories"][category_key]
    databases = list(cat["databases"].keys())
    scopes = data["scopes"]

    print()
    db = choose_from_list("Which database", databases)
    if db is None:
        return

    print()
    scope = choose_from_list("Which scope/provider", scopes)
    if scope is None:
        return

    current = cat["databases"][db].get(scope, "untested")
    print(f"\nCurrent status for {db} / {scope}: {STATUS_SYMBOLS[current]}")
    print("  [P]ass  [F]ail  [A] Partial  [U]ntested  (any other key cancels)")
    key = input("Set status: ").strip().lower()

    if key in STATUS_KEYS:
        cat["databases"][db][scope] = STATUS_KEYS[key]
        save_data(data)
        print(f"[SAVED] {db} / {scope} -> {STATUS_SYMBOLS[STATUS_KEYS[key]]}")
    else:
        print("[CANCELLED] No change made.")
    input("\nPress Enter to continue...")


def add_note(data, category_key):
    print()
    db = input("Database this note is about (or blank to cancel): ").strip()
    if not db:
        return
    note_text = input("Note: ").strip()
    if not note_text:
        return
    key = f"{category_key}:{db}"
    data.setdefault("notes", {})[key] = note_text
    save_data(data)
    print("[SAVED] Note added.")
    input("\nPress Enter to continue...")


def main_menu(data):
    categories = list(data["categories"].keys())
    current_category = categories[0]

    while True:
        print_matrix(data, current_category)

        print("Commands:")
        print("  [1-9] Switch category   [e] Edit a cell   [n] Add a note")
        print("  [r] Reset a category to untested   [q] Quit")
        print()
        for i, key in enumerate(categories, 1):
            marker = " <-- current" if key == current_category else ""
            print(f"  {i}) {data['categories'][key]['label']}{marker}")
        print()

        choice = input("Command: ").strip().lower()

        if choice == "q":
            print("Progress saved. Bye.")
            break
        elif choice == "e":
            edit_cell(data, current_category)
        elif choice == "n":
            add_note(data, current_category)
        elif choice == "r":
            confirm = input(f"Reset ALL cells in '{data['categories'][current_category]['label']}' to untested? (y/N): ").strip().lower()
            if confirm == "y":
                for db in data["categories"][current_category]["databases"]:
                    for scope in data["scopes"]:
                        data["categories"][current_category]["databases"][db][scope] = "untested"
                save_data(data)
                print("[RESET] Category cleared.")
                input("Press Enter to continue...")
        elif choice.isdigit() and 1 <= int(choice) <= len(categories):
            current_category = categories[int(choice) - 1]
        else:
            print("Unrecognized command.")
            input("Press Enter to continue...")


if __name__ == "__main__":
    matrix_data = load_data()
    try:
        main_menu(matrix_data)
    except KeyboardInterrupt:
        print("\n\nInterrupted -- all prior changes were already saved.")
        sys.exit(0)
