#!/usr/bin/env python3
"""Runs yowah-bench scenarios while monitoring for competing CPU-intensive tasks.

If an expensive external task (compilers, tests, other benchmarks, or high-CPU
processes) runs while a scenario is being measured, this monitor kills the
tainted attempt, waits for the host to quiet down, and restarts the scenario.
"""
import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path


DEFAULT_INTERFERENCE_NAMES = {
    "swift-frontend",
    "swift-build",
    "swift-test",
    "swiftpm-testing-helper",
    "YowahPackageTests",
    "yowah-bench",
    "TwoPanePackageTests",
    "twopane-bench",
    "xcodebuild",
    "clang",
    "ld",
}

SYSTEM_IGNORE_COMMS = {
    "kernel_task",
    "WindowServer",
    "fseventsd",
}

ALL_SCENARIOS = ["launch", "diff", "interaction", "bundle"]
MAX_MERGE_KEYS = {"main_thread_disk_calls", "scroll_frame_render_p95_ms"}
PRESERVE_FIRST_KEYS = {"launch_to_usable_ms"}


def descendants_of(root_pid, children_map):
    seen = {root_pid}
    stack = [root_pid]
    while stack:
        cur = stack.pop()
        for child in children_map.get(cur, ()):
            if child not in seen:
                seen.add(child)
                stack.append(child)
    return seen


def sample_processes():
    res = subprocess.run(
        ["/bin/ps", "-Ao", "pid=,ppid=,pcpu=,etime=,command="],
        capture_output=True,
        text=True,
        check=False,
    )
    procs = []
    children_map = {}
    pcpu_by_pid = {}
    for raw in res.stdout.splitlines():
        parts = raw.strip().split(None, 4)
        if len(parts) < 5:
            continue
        try:
            pid = int(parts[0])
            ppid = int(parts[1])
            pcpu = float(parts[2])
        except ValueError:
            continue
        etime = parts[3]
        cmd = parts[4]
        exe = cmd.split()[0]
        base = os.path.basename(exe.strip("()"))
        procs.append((pid, ppid, pcpu, etime, base, cmd))
        children_map.setdefault(ppid, []).append(pid)
        pcpu_by_pid[pid] = pcpu
    return procs, children_map, pcpu_by_pid


def check_interference(
    bench_pid,
    monitor_pid,
    custom_pattern,
    max_single_pcpu,
    max_total_pcpu,
    min_interference_pcpu,
):
    procs, children_map, pcpu_by_pid = sample_processes()
    excluded = {monitor_pid, os.getppid()}
    if bench_pid is not None:
        excluded |= descendants_of(bench_pid, children_map)

    unrelated_total = 0.0
    hogs = []

    for pid, ppid, pcpu, etime, base, cmd in procs:
        if pid in excluded or pid <= 1:
            continue
        if custom_pattern is not None:
            if custom_pattern.search(cmd):
                return f"matching process pid={pid} ({base})", True
            continue

        if base in DEFAULT_INTERFERENCE_NAMES:
            tree = descendants_of(pid, children_map) - excluded
            tree_pcpu = sum(pcpu_by_pid.get(d, 0.0) for d in tree)
            if tree_pcpu >= min_interference_pcpu:
                return f"competing build/test process pid={pid} ({base}, {tree_pcpu:.1f}% CPU)", True
            continue

        if base == "YowahApp" and pcpu >= 15.0:
            return f"external YowahApp launch pid={pid} ({pcpu:.1f}% CPU)", True

        if base in ("tccd", "runningboardd") and pcpu >= 55.0:
            hogs.append(f"{base}({pcpu:.0f}%)")

        if base in SYSTEM_IGNORE_COMMS:
            continue

        unrelated_total += pcpu
        if pcpu >= max_single_pcpu:
            hogs.append(f"{base}[{pid}]({pcpu:.0f}%)")

    if custom_pattern is not None:
        return None, False

    if hogs:
        return f"CPU hog {', '.join(hogs[:3])}", False
    if unrelated_total >= max_total_pcpu:
        return f"total external CPU {unrelated_total:.0f}% >= {max_total_pcpu:.0f}%", False
    return None, False


def emit_log(msg, log_handle):
    target = log_handle if log_handle is not None else sys.stderr
    print(msg, file=target, flush=True)


def wait_for_quiet(
    monitor_pid,
    custom_pattern,
    max_single_pcpu,
    max_total_pcpu,
    min_interference_pcpu,
    timeout_sec,
    log_handle,
):
    deadline = time.monotonic() + timeout_sec
    clean_streak = 0
    printed_wait = False
    while time.monotonic() < deadline:
        reason, _ = check_interference(
            None,
            monitor_pid,
            custom_pattern,
            max_single_pcpu,
            max_total_pcpu,
            min_interference_pcpu,
        )
        if reason is None:
            clean_streak += 1
            if clean_streak >= 2:
                return True
        else:
            clean_streak = 0
            if not printed_wait:
                emit_log(f"Perf isolation: waiting for quiet host ({reason})...", log_handle)
                printed_wait = True
        time.sleep(0.20 if custom_pattern is not None else 0.35)
    return False


def kill_process_tree(proc):
    _, children_map, _ = sample_processes()
    tree_pids = descendants_of(proc.pid, children_map)
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    for pid in tree_pids:
        if pid != proc.pid:
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    try:
        proc.wait(timeout=2.0)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        proc.wait()
    _, children_map, _ = sample_processes()
    for pid in tree_pids | descendants_of(proc.pid, children_map):
        if pid != proc.pid:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


def run_direct(cmd, out_path, env):
    with open(out_path, "wb") as out_f:
        proc = subprocess.Popen(cmd, env=env, stdout=out_f)
        return proc.wait()


def run_isolated_step(
    cmd,
    out_path,
    env,
    label,
    max_attempts,
    poll_interval,
    quiet_timeout,
    max_single_pcpu,
    max_total_pcpu,
    min_interference_pcpu,
    spike_samples_needed,
    custom_pattern,
    log_handle,
):
    monitor_pid = os.getpid()
    for attempt in range(1, max_attempts + 1):
        is_final = attempt == max_attempts
        wait_for_quiet(
            monitor_pid,
            custom_pattern,
            max_single_pcpu,
            max_total_pcpu,
            min_interference_pcpu,
            quiet_timeout,
            log_handle,
        )

        attempt_out = out_path.with_name(f"{out_path.name}.{label}.attempt{attempt}")
        attempt_tmp = Path(tempfile.mkdtemp(prefix="Yowah-perf-run-", suffix=".noindex")).resolve()
        attempt_env = dict(env, TMPDIR=str(attempt_tmp))
        tainted_reason = [None]
        stop_event = threading.Event()

        try:
            with open(attempt_out, "wb") as out_f:
                proc = subprocess.Popen(
                    cmd,
                    env=attempt_env,
                    stdout=out_f,
                    stderr=log_handle if log_handle is not None else None,
                    start_new_session=True,
                )

                def watcher():
                    spike_streak = 0
                    while not stop_event.wait(poll_interval):
                        if proc.poll() is not None:
                            return
                        reason, immediate = check_interference(
                            proc.pid,
                            monitor_pid,
                            custom_pattern,
                            max_single_pcpu,
                            max_total_pcpu,
                            min_interference_pcpu,
                        )
                        if reason is None:
                            spike_streak = 0
                            continue
                        if immediate:
                            spike_streak = spike_samples_needed
                        else:
                            spike_streak += 1
                        if spike_streak >= spike_samples_needed:
                            tainted_reason[0] = reason
                            if not is_final:
                                kill_process_tree(proc)
                            return

                thread = threading.Thread(target=watcher, daemon=True)
                thread.start()
                status = proc.wait()
                stop_event.set()
                thread.join(timeout=2.0)
        finally:
            if attempt_tmp.name.startswith("Yowah-perf-run-") and str(attempt_tmp).startswith(
                ("/var/folders/", "/private/var/folders/", "/tmp/", "/private/tmp/")
            ):
                shutil.rmtree(attempt_tmp, ignore_errors=True)

        if tainted_reason[0] is not None and not is_final:
            attempt_out.unlink(missing_ok=True)
            emit_log(
                f"Perf isolation: interference detected during attempt {attempt}/{max_attempts} "
                f"({tainted_reason[0]}); rerunning...",
                log_handle,
            )
            continue

        if tainted_reason[0] is not None and is_final:
            emit_log(
                f"Perf isolation: warning — final attempt {attempt}/{max_attempts} saw {tainted_reason[0]}",
                log_handle,
            )

        if status != 0:
            attempt_out.unlink(missing_ok=True)
            if log_handle is not None:
                log_handle.flush()
            return status if status >= 0 else 128 - status

        attempt_out.replace(out_path)
        return 0

    return 1


def merge_measurements(into_dict, part_dict):
    for key, val in part_dict.items():
        if key == "_profile" and isinstance(val, dict):
            prof = into_dict.setdefault("_profile", {})
            if isinstance(prof, dict):
                prof.update(val)
        elif key in PRESERVE_FIRST_KEYS and key in into_dict:
            continue
        elif key in MAX_MERGE_KEYS and key in into_dict and isinstance(into_dict[key], (int, float)) and isinstance(val, (int, float)):
            into_dict[key] = max(into_dict[key], val)
        else:
            into_dict[key] = val


def main():
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("bench_exe")
    parser.add_argument("out_path")
    parser.add_argument("--scenario", default="all")
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--log-file", default=None)
    if len(sys.argv) < 3:
        print("Usage: perf-monitor.py <bench-executable> <measurements-file>", file=sys.stderr)
        return 2
    args = parser.parse_args()

    bench_exe = args.bench_exe
    out_path = Path(args.out_path)
    env = dict(os.environ)
    env["YOWAH_UNATTENDED"] = "1"
    is_real_bench = os.path.basename(bench_exe) == "yowah-bench"

    isolate_env = env.get("YOWAH_PERF_ISOLATE")
    if isolate_env == "0" or (isolate_env != "1" and not is_real_bench):
        cmd = [bench_exe]
        if is_real_bench:
            cmd += ["--scenario", args.scenario]
            if args.profile:
                cmd.append("--profile")
        return run_direct(cmd, out_path, env)

    max_attempts = max(1, int(env.get("YOWAH_PERF_MAX_ATTEMPTS", "3")))
    poll_interval = float(env.get("YOWAH_PERF_POLL_SEC", "0.20"))
    quiet_timeout = float(env.get("YOWAH_PERF_QUIET_TIMEOUT", "15"))
    max_single_pcpu = float(env.get("YOWAH_PERF_MAX_SINGLE_PCPU", "90"))
    max_total_pcpu = float(env.get("YOWAH_PERF_MAX_EXTERNAL_PCPU", "180"))
    min_interference_pcpu = float(env.get("YOWAH_PERF_MIN_INTERFERENCE_PCPU", "5.0"))
    spike_samples_needed = max(1, int(env.get("YOWAH_PERF_SPIKE_SAMPLES", "3")))
    pattern_str = env.get("YOWAH_PERF_INTERFERENCE_PATTERN")
    custom_pattern = re.compile(pattern_str) if pattern_str else None

    log_handle = None
    if args.log_file and custom_pattern is None:
        log_path = Path(args.log_file)
        log_path.parent.mkdir(parents=True, exist_ok=True)
        log_handle = open(log_path, "w", encoding="utf-8")

    try:
        if not is_real_bench:
            return run_isolated_step(
                [bench_exe],
                out_path,
                env,
                "bench",
                max_attempts,
                poll_interval,
                quiet_timeout,
                max_single_pcpu,
                max_total_pcpu,
                min_interference_pcpu,
                spike_samples_needed,
                custom_pattern,
                log_handle,
            )

        scenarios = ALL_SCENARIOS if args.scenario == "all" else [args.scenario]
        combined = {}
        for idx, scen in enumerate(scenarios):
            if idx > 0 and scen in ("launch", "interaction"):
                time.sleep(0.20)
            scen_out = out_path.with_name(f"{out_path.name}.{scen}.json")
            cmd = [bench_exe, "--scenario", scen]
            if args.profile:
                cmd.append("--profile")
            rc = run_isolated_step(
                cmd,
                scen_out,
                env,
                scen,
                max_attempts,
                poll_interval,
                quiet_timeout,
                max_single_pcpu,
                max_total_pcpu,
                min_interference_pcpu,
                spike_samples_needed,
                custom_pattern,
                log_handle,
            )
            if rc != 0:
                scen_out.unlink(missing_ok=True)
                return rc
            try:
                part = json.loads(scen_out.read_text(encoding="utf-8"))
            finally:
                scen_out.unlink(missing_ok=True)
            merge_measurements(combined, part)

        out_path.write_text(json.dumps(combined, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        return 0
    finally:
        if log_handle is not None:
            log_handle.close()


if __name__ == "__main__":
    sys.exit(main())
