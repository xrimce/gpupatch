#!/usr/bin/env python3
"""One-shot, bounded experiments. All writes confined to this directory."""
import argparse
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
CASES = ("lod-sample", "lod-query-compute", "lod-query", "dynlib", "functions", "icb", "rt")


def bounded(command, env=None):
    process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, start_new_session=True)
    try:
        output, _ = process.communicate(timeout=30)
        return process.returncode, output.decode(errors="replace"), False
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        output, _ = process.communicate()
        return process.returncode, output.decode(errors="replace"), True


def stats(path):
    p = subprocess.run(["/usr/sbin/ioreg", "-l", "-w0"], capture_output=True,
                       text=True, timeout=10, check=True)
    lines = "\n".join(line for line in p.stdout.splitlines() if "recoveryCount" in line) + "\n"
    path.write_text(lines)
    counts = tuple(int(n) for n in re.findall(r'"recoveryCount"\s*=\s*(\d+)', lines))
    times = tuple(int(n) for n in re.findall(r'"lastRecoveryTime"\s*=\s*(\d+)', lines))
    if not counts or not times:
        raise RuntimeError("GPU recovery statistics unavailable; refusing workload")
    print(lines, end="", flush=True)
    return counts, times


def stop(reason):
    (ROOT / "STOP").write_text(reason + "\n")
    raise SystemExit("STOP: " + reason)


def build():
    flags = ["clang", "-Wall", "-Wextra", "-Werror", "-fobjc-arc", "-O2",
             "-framework", "Foundation", "-framework", "Metal"]
    commands = [flags + ["cap_exec_probe.m", "-o", "cap_exec_probe"],
                flags + ["-dynamiclib", "exp_getters.m", "-o", "exp_getters.dylib"],
                ["codesign", "--force", "--sign", "-", "exp_getters.dylib"],
                ["codesign", "--verify", "--strict", "exp_getters.dylib"]]
    for i, command in enumerate(commands):
        rc, output, timeout = bounded(command)
        (ROOT / f"build-{i}.log").write_text(output)
        print("BUILD", command, "exit=", rc, "timeout=", timeout, flush=True)
        print(output, end="", flush=True)
        if rc or timeout:
            raise SystemExit("Build failed; no probes launched")


def run(case, mode):
    name = f"{mode}-{case}"
    logfile = ROOT / f"{name}.log"
    if logfile.exists():
        raise SystemExit(f"Refusing repeat experiment: {name}")
    if (ROOT / "STOP").exists():
        raise SystemExit("Prior STOP exists; refusing workload")
    # Use a mode-specific reservation even if launch or stats collection fails.
    logfile.touch(exist_ok=False)
    before = stats(ROOT / f"{name}-before-ioreg.log")
    if any(before[0]) or any(before[1]):
        stop("GPU already reports a recovery; no further probes")
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("DYLD_", "AP7_", "EXP_CAPS", "MTL_"))}
    env["TMPDIR"] = str(ROOT / "tmp") + "/"
    env["CLANG_MODULE_CACHE_PATH"] = str(ROOT / "module-cache")
    if mode == "spoof":
        env["EXP_CAPS"] = case
        env["DYLD_INSERT_LIBRARIES"] = str(ROOT / "exp_getters.dylib")
    print("RUN", name, flush=True)
    rc, output, timeout = bounded([str(ROOT / "cap_exec_probe"), case], env)
    logfile.write_text(output)
    print(output, end="", flush=True)
    try:
        after = stats(ROOT / f"{name}-after-ioreg.log")
    except Exception as error:
        stop(f"Cannot establish GPU health after {name}: {error}")
    result = {"case": case, "mode": mode, "exit": rc, "timeout": timeout,
              "before": before, "after": after, "log": logfile.name}
    (ROOT / f"{name}.json").write_text(json.dumps(result, indent=2) + "\n")
    print("RESULT", json.dumps(result), flush=True)
    if timeout or before != after:
        stop(f"{name}: timeout={timeout}, recovery statistics changed={before != after}")


def main():
    if ROOT != Path("/Volumes/devbox/workspace/gpupatch/build/exp-caps"):
        raise SystemExit("Run only in the authorized remote experiment directory")
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("build", "baseline", "spoof"))
    parser.add_argument("cases", nargs="*", choices=CASES)
    args = parser.parse_args()
    os.chdir(ROOT)
    (ROOT / "tmp").mkdir(exist_ok=True)
    if args.action == "build":
        build()
    else:
        if not args.cases:
            raise SystemExit("Explicit case names required; no automatic retries")
        for case in args.cases:
            run(case, args.action)


if __name__ == "__main__":
    main()
