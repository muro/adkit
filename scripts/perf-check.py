#!/usr/bin/env python3
"""Checks benchmark measurements against budgets/waivers and prints a compact summary table."""
import argparse
import json
import math
import sys


SCENARIO_BUDGETS = {
    "launch": ["launch_to_usable_ms", "warm_cli_open_ms", "main_thread_disk_calls"],
    "diff": [
        "diff_10k_lines_ms",
        "diff_100k_first_screen_ms",
        "diff_100k_full_ms",
        "diff_100mb_first_screen_ms",
        "ast_diff_2k_lines_ms",
        "ast_diff_10k_lines_ms",
        "main_thread_disk_calls",
    ],
    "interaction": [
        "keypress_to_drawn_ms",
        "scroll_frame_render_p95_ms",
        "search_100k_lines_ms",
        "idle_memory_mb",
        "main_thread_disk_calls",
    ],
    "bundle": ["bundle_size_mb"],
}


def fmt_num(val, is_zero_int=False):
    if is_zero_int and val == int(val):
        return f"{int(val)}"
    return f"{val:.2f}"


def fmt_margin(diff, is_zero_int=False):
    if is_zero_int and diff == int(diff):
        return f"{int(diff)}"
    return f"{diff:+.2f}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("measurements")
    parser.add_argument("budgets")
    parser.add_argument("waivers")
    parser.add_argument("--scenario", default="all", choices=["all", *SCENARIO_BUDGETS])
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--log-path", default=None)
    args = parser.parse_args()

    with open(args.measurements, encoding="utf-8") as f:
        measurements = json.load(f)
    with open(args.budgets, encoding="utf-8") as f:
        budgets = json.load(f)
    with open(args.waivers, encoding="utf-8") as f:
        waivers = json.load(f)

    failed = False
    notices = []

    for name, waiver in waivers.items():
        if name not in budgets or not isinstance(budgets[name], dict):
            notices.append(f"Invalid waiver for unknown budget: {name}")
            failed = True
        elif budgets[name].get("waivable", True) is False:
            notices.append(f"Waiver forbidden: {name}")
            failed = True
        elif (
            not isinstance(waiver, dict)
            or not all(key in waiver for key in ("value", "task", "reason"))
            or not isinstance(waiver["value"], (int, float))
            or not math.isfinite(waiver["value"])
            or waiver["value"] < 0
        ):
            notices.append(f"Invalid waiver: {name}")
            failed = True

    for name, value in measurements.items():
        if name.startswith("_"):
            continue
        if not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
            notices.append(f"Invalid measurement: {name}")
            failed = True

    for line in notices:
        print(line)

    budget_keys = [k for k in budgets.keys() if not k.startswith("_")]
    if args.scenario == "all":
        required = {name for names in SCENARIO_BUDGETS.values() for name in names}
    else:
        required = set(SCENARIO_BUDGETS[args.scenario])
        budget_keys = [k for k in budget_keys if k in required or k in measurements]
    for name in sorted(required.difference(budgets)):
        print(f"Missing budget: {name}")
        failed = True

    rows = []
    passed_count = 0
    checked_count = 0

    for name in budget_keys:
        budget = budgets[name]
        if name not in measurements:
            if name in required:
                rows.append((name, "-", f"{budget['max']}", "-", "FAIL (missing)"))
                checked_count += 1
                failed = True
            else:
                rows.append((name, "-", f"{budget['max']}", "-", "SKIP"))
            continue

        checked_count += 1
        value = measurements[name]
        is_zero_int = budget["max"] == 0
        waived = False
        if (
            name in waivers
            and isinstance(waivers[name], dict)
            and isinstance(waivers[name].get("value"), (int, float))
            and budget.get("waivable", True)
        ):
            limit = waivers[name]["value"] * 1.1
            waived = True
        else:
            limit = budget["max"]

        over = value > limit
        if over:
            failed = True
            status = "FAIL (waived)" if waived else "FAIL"
        else:
            passed_count += 1
            status = "WAIVED" if waived else "PASS"

        rows.append(
            (
                name,
                fmt_num(value, is_zero_int),
                fmt_num(limit, is_zero_int),
                fmt_margin(value - limit, is_zero_int),
                status,
            )
        )

    if rows:
        name_w = max(28, max(len(r[0]) for r in rows))
        header = f"{'Metric':<{name_w}}  {'Measured':>10}  {'Budget':>10}  {'Margin':>10}  Status"
        rule = "-" * len(header)
        print(header)
        print(rule)
        for name, meas, lim, marg, status in rows:
            print(f"{name:<{name_w}}  {meas:>10}  {lim:>10}  {marg:>10}  {status}")
        print(rule)

    verdict = "FAIL" if failed else "PASS"
    scen_note = "" if args.scenario == "all" else f", scenario={args.scenario}"
    log_note = f" | Log: {args.log_path}" if args.log_path else ""
    print(f"Result: {verdict} ({passed_count}/{checked_count} budgets{scen_note}){log_note}")

    unbudgeted_keys = sorted(
        k
        for k, v in measurements.items()
        if not k.startswith("_")
        and k not in budgets
        and isinstance(v, (int, float))
        and math.isfinite(v)
    )
    if unbudgeted_keys:
        print("Unbudgeted metrics: " + ", ".join(f"{k}={fmt_num(measurements[k])}" for k in unbudgeted_keys))

    if args.profile and isinstance(measurements.get("_profile"), dict):
        print("\nProfile details:")
        print(json.dumps(measurements["_profile"], indent=2, sort_keys=True))

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
