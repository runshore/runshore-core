#!/usr/bin/env python3
"""observability/newrelic/dashboards/build_assessment_dashboards.py  (dbplat-assessment-dashboards)

New Relic version of the per-database ASSESSMENT dashboards (same layout as Splunk
and PMM). Data: DbplatTestResult events, one per test check, sent by
platform/lib/ship_results.py (Event API with the insert key in ADMIN).
Installed by install_dashboards.py with the workload dashboards.
Scope picker (Docker, Kubernetes, AWS, Azure, GCP; all ticked by default) filters every panel (dbplat-assessment-scope).

Run:  python3 observability/newrelic/dashboards/build_assessment_dashboards.py
Writes dbplat-assessment-<db>.json next to this file.
"""
import json, os

SCOPES = [("docker", "Docker"), ("kubernetes", "Kubernetes"), ("aws", "AWS"), ("azure", "Azure"), ("gcp", "GCP")]
TITLES = {"mysql": "MySQL", "postgres": "PostgreSQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}


def w(title, viz, col, row, width, height, nrql):
    return {"title": title, "viz": viz, "column": col, "row": row, "width": width, "height": height,
            "candidates": [{"nrql": nrql, "probe": nrql.replace(" AND scope IN ({{scope}})", "").split(" SINCE ")[0].split(" TIMESERIES")[0] + " SINCE 1 month ago"}]}


def spec(db):
    F = "FROM DbplatTestResult WHERE database = '%s' AND scope IN ({{scope}})" % db
    O = F + " AND `check` = 'OVERALL'"
    W = [
        w("Last result (per test)", "viz.table", 1, 1, 3, 3, "SELECT latest(outcome) AS result, latest(scope) AS scope %s FACET test SINCE 1 month ago" % O),
        w("Pass rate (runs)", "viz.billboard", 4, 1, 3, 3, "SELECT percentage(count(*), WHERE outcome = 'PASS') AS pass_rate %s SINCE 1 month ago" % O),
        w("Last run duration (s)", "viz.billboard", 7, 1, 3, 3, "SELECT latest(duration_s) AS seconds %s FACET test SINCE 1 month ago" % O),
        w("Runs", "viz.billboard", 10, 1, 3, 3, "SELECT count(*) AS runs %s SINCE 1 month ago" % O),
        w("Results over time (runs per day)", "viz.bar", 1, 4, 6, 3, "SELECT count(*) %s FACET outcome SINCE 1 month ago TIMESERIES 1 day" % O),
        w("Duration by test (s)", "viz.line", 7, 4, 6, 3, "SELECT average(duration_s) %s FACET test SINCE 1 month ago TIMESERIES 1 day" % O),
        w("Latest checks", "viz.table", 1, 7, 6, 4, "SELECT latest(outcome) AS result, latest(detail) AS detail, latest(platform_version) AS version %s FACET check_id SINCE 1 month ago LIMIT 100" % F),
        w("History by platform version", "viz.table", 7, 7, 6, 4,
          "SELECT filter(count(*), WHERE outcome = 'PASS') AS passed, filter(count(*), WHERE outcome = 'FAIL') AS failed, latest(timestamp) AS last %s FACET platform_version, test SINCE 1 month ago" % O),
    ]
    return {"name": "Assessment - " + TITLES[db], "database": db, "label": TITLES[db], "kind": "assessment",
            "up": "SELECT count(*) %s SINCE 1 month ago" % F,
            "description": "Every test check with its test ID and platform version (dbplat-assessment-dashboards). "
                           "Built by observability/newrelic/dashboards/build_assessment_dashboards.py.",
            "variables": [{"name": "scope", "title": "Scope", "type": "ENUM", "isMultiSelection": True,
                           "replacementStrategy": "STRING", "items": [{"title": t, "value": v} for v, t in SCOPES],
                           "defaultValues": [{"value": {"string": v}} for v, _ in SCOPES]}],
            "pages": [{"name": "Assessment", "widgets": W}]}


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    for db in TITLES:
        p = os.path.join(here, "dbplat-assessment-%s.json" % db)
        with open(p, "w") as fh:
            json.dump(spec(db), fh, indent=1)
            fh.write("\n")
        print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
