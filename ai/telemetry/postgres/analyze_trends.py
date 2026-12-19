#!/usr/bin/env python3

import json
import math
import statistics
import sys
from pathlib import Path


def percent_change(old, new):
    if old == 0:
        return None
    return ((new - old) / abs(old)) * 100.0


def slope(values):
    if len(values) < 2:
        return 0.0

    x = list(range(len(values)))
    x_mean = statistics.mean(x)
    y_mean = statistics.mean(values)

    numerator = sum(
        (a - x_mean) * (b - y_mean)
        for a, b in zip(x, values)
    )

    denominator = sum(
        (a - x_mean) ** 2
        for a in x
    )

    if denominator == 0:
        return 0.0

    return numerator / denominator


def classify_change(values):
    if len(values) < 3:
        return "insufficient_data"

    width = max(1, len(values) // 3)

    first = statistics.mean(values[:width])
    last = statistics.mean(values[-width:])

    change = percent_change(first, last)

    if change is None:
        return "unknown"

    if change >= 20:
        return "strong_increase"

    if change >= 5:
        return "increase"

    if change <= -20:
        return "strong_decrease"

    if change <= -5:
        return "decrease"

    return "stable"


def analyse_metric(name, values, unit=""):
    clean = [
        float(value)
        for value in values
        if value is not None
        and not math.isnan(float(value))
    ]

    if len(clean) < 2:
        return {
            "metric": name,
            "status": "insufficient_data",
        }

    return {
        "metric": name,
        "samples": len(clean),
        "minimum": min(clean),
        "maximum": max(clean),
        "average": statistics.mean(clean),
        "latest": clean[-1],
        "trend": classify_change(clean),
        "slope": slope(clean),
        "unit": unit,
    }


def correlate(findings):
    metrics = {
        item["metric"]: item
        for item in findings
        if "trend" in item
    }

    correlations = []

    increasing = {"increase", "strong_increase"}

    if (
        metrics.get("transactions")
        and metrics.get("latency")
        and metrics["transactions"]["trend"] in increasing
        and metrics["latency"]["trend"] in increasing
    ):
        correlations.append({
            "type": "workload_latency",
            "signals": ["transactions", "latency"],
            "observation":
                "Transaction volume and latency are both increasing.",
            "interpretation":
                "The signals are temporally correlated. Investigate "
                "workload growth, contention and query cost.",
            "confidence": "moderate",
        })

    if (
        metrics.get("connections")
        and metrics.get("transactions")
        and metrics["connections"]["trend"] in increasing
        and metrics["transactions"]["trend"] in increasing
    ):
        correlations.append({
            "type": "connection_workload",
            "signals": ["connections", "transactions"],
            "observation":
                "Connections and transaction activity are increasing together.",
            "interpretation":
                "The database is experiencing increased application "
                "concurrency or workload.",
            "confidence": "moderate",
        })

    if (
        metrics.get("errors")
        and metrics.get("latency")
        and metrics["errors"]["trend"] in increasing
        and metrics["latency"]["trend"] in increasing
    ):
        correlations.append({
            "type": "errors_latency",
            "signals": ["errors", "latency"],
            "observation":
                "Error volume and latency are increasing together.",
            "interpretation":
                "Investigate failing operations, retries and resource "
                "contention around the same time period.",
            "confidence": "moderate",
        })

    return correlations


def main():
    if len(sys.argv) != 2:
        print(
            f"usage: {sys.argv[0]} <telemetry-series.json>",
            file=sys.stderr,
        )
        sys.exit(2)

    path = Path(sys.argv[1])

    with path.open(encoding="utf-8") as fh:
        source = json.load(fh)

    findings = []

    for name, values in source.get("series", {}).items():
        findings.append(analyse_metric(name, values))

    result = {
        "platform": source.get("platform", "postgresql"),
        "analysis_type": "trend_and_correlation",
        "findings": findings,
        "correlations": correlate(findings),
    }

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
