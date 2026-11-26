#!/usr/bin/env python3
"""observability/pmm/dashboards/build_assessment_dashboards.py  (dbplat-assessment-dashboards)

PMM version of the per-database ASSESSMENT dashboards (same layout as Splunk and
New Relic). Data: metrics pushed by platform/lib/ship_results.py into PMM's
metrics store, one sample per test check:
  dbplat_test_result{database,scope,test,check,check_id,version,run_id}  every check, 1 = PASS, 0 = FAIL
  dbplat_test_run_result{database,scope,test}            each run's verdict (one series per test)
  dbplat_test_run_duration_seconds{database,scope,test}  each run's duration
PMM does not monitor Sybase, but test results are platform data: Sybase gets one too.
Scope picker (All, Docker, Kubernetes, AWS, Azure, GCP) filters every panel (dbplat-assessment-scope).

Run:  python3 observability/pmm/dashboards/build_assessment_dashboards.py
Writes dbplat-assessment-<db>.json next to this file.
"""
import json, os

SCOPES = [("docker", "Docker"), ("kubernetes", "Kubernetes"), ("aws", "AWS"), ("azure", "Azure"), ("gcp", "GCP")]
TITLES = {"mysql": "MySQL", "postgres": "PostgreSQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}
DS = {"type": "prometheus", "uid": "${DS_METRICS}"}
W = "[$__range]"
PASSFAIL = [{"type": "value", "options": {"1": {"text": "PASS", "color": "green"}, "0": {"text": "FAIL", "color": "red"}}}]


def t(expr, legend="", ref="A", instant=False, fmt=None):
    d = {"expr": expr, "refId": ref, "datasource": DS}
    if legend:
        d["legendFormat"] = legend
    if instant:
        d["instant"] = True
        d["range"] = False
    if fmt:
        d["format"] = fmt
    return d


def stat(pid, title, targets, x, unit="short", mappings=None, decimals=None):
    dflt = {"unit": unit}
    if mappings:
        dflt["mappings"] = mappings
    if decimals is not None:
        dflt["decimals"] = decimals
    return {"id": pid, "type": "stat", "title": title, "datasource": DS, "gridPos": {"x": x, "y": 0, "w": 6, "h": 4},
            "fieldConfig": {"defaults": dflt, "overrides": []},
            "options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "value", "graphMode": "none", "textMode": "value_and_name"},
            "targets": targets}


def dashboard(db):
    L = 'database="%s",scope=~"$scope"' % db
    O = 'database="%s",scope=~"$scope",check="OVERALL"' % db
    panels = [
        stat(1, "Last result (per test)", [t("last_over_time(dbplat_test_run_result{%s}%s)" % (L, W), "{{test}} ({{scope}})", instant=True)], 0, mappings=PASSFAIL),
        stat(2, "Pass rate (runs in range)", [t("100 * sum(sum_over_time(dbplat_test_run_result{%s}%s)) / sum(count_over_time(dbplat_test_run_result{%s}%s))" % (L, W, L, W), instant=True)], 6, "percent", decimals=0),
        stat(3, "Last run duration (s)", [t("last_over_time(dbplat_test_run_duration_seconds{%s}%s)" % (L, W), "{{test}}", instant=True)], 12, "s"),
        stat(4, "Runs", [t("sum(count_over_time(dbplat_test_run_result{%s}%s))" % (L, W), instant=True)], 18),
        {"id": 5, "type": "timeseries", "title": "Results over time (1 = PASS, 0 = FAIL)", "datasource": DS,
         "gridPos": {"x": 0, "y": 4, "w": 12, "h": 7},
         "fieldConfig": {"defaults": {"min": 0, "max": 1, "custom": {"drawStyle": "points", "pointSize": 8}}, "overrides": []},
         "options": {"legend": {"displayMode": "list", "placement": "bottom"}},
         "targets": [t("dbplat_test_run_result{%s}" % L, "{{test}} ({{scope}})")]},
        {"id": 6, "type": "timeseries", "title": "Duration by test (s)", "datasource": DS,
         "gridPos": {"x": 12, "y": 4, "w": 12, "h": 7},
         "fieldConfig": {"defaults": {"unit": "s", "custom": {"drawStyle": "points", "pointSize": 8}}, "overrides": []},
         "options": {"legend": {"displayMode": "list", "placement": "bottom"}},
         "targets": [t("dbplat_test_run_duration_seconds{%s}" % L, "{{test}} ({{scope}})")]},
        {"id": 7, "type": "table", "title": "Checks in range (latest value of each)", "datasource": DS,
         "gridPos": {"x": 0, "y": 11, "w": 12, "h": 8},
         "fieldConfig": {"defaults": {"mappings": PASSFAIL}, "overrides": []},
         "transformations": [{"id": "labelsToFields", "options": {}},
                             {"id": "organize", "options": {"excludeByName": {"Time": True, "__name__": True, "database": True, "run_id": True, "check": True},
                                                            "renameByName": {"Value": "result"}}}],
         "targets": [t("last_over_time(dbplat_test_result{%s}%s)" % (L, W), instant=True, fmt="table")]},
        {"id": 8, "type": "table", "title": "History by platform version (runs passed / run)", "datasource": DS,
         "gridPos": {"x": 12, "y": 11, "w": 12, "h": 8},
         "transformations": [{"id": "labelsToFields", "options": {}}],
         "targets": [t("sum by (version, test) (sum_over_time(dbplat_test_result{%s}%s))" % (O, W), instant=True, fmt="table", ref="A"),
                     t("sum by (version, test) (count_over_time(dbplat_test_result{%s}%s))" % (O, W), instant=True, fmt="table", ref="B")]},
    ]
    return {"uid": "dbplat-assessment-" + db, "title": "Assessment - " + TITLES[db], "tags": ["dbplat", "dbplat-assessment"],
            "description": "Every test check with its test ID and platform version (dbplat-assessment-dashboards). "
                           "Built by observability/pmm/dashboards/build_assessment_dashboards.py.",
            "timezone": "browser", "schemaVersion": 39, "refresh": "1m", "editable": True,
            "time": {"from": "now-30d", "to": "now"}, "panels": panels, "templating": {"list": [scope_variable()]}}


def scope_variable():
    opts = [{"text": "All", "value": "$__all", "selected": True}] + [{"text": t, "value": v, "selected": False} for v, t in SCOPES]
    return {"name": "scope", "label": "Scope", "type": "custom", "query": ",".join(v for v, _ in SCOPES),
            "includeAll": True, "allValue": ".*", "multi": False, "hide": 0,
            "current": {"text": "All", "value": "$__all"}, "options": opts}


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    for db in TITLES:
        p = os.path.join(here, "dbplat-assessment-%s.json" % db)
        with open(p, "w") as fh:
            json.dump(dashboard(db), fh, indent=1)
            fh.write("\n")
        print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
