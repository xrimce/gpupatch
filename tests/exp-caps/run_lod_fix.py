#!/usr/bin/env python3
"""One-shot LOD-candidate/ICB verification, isolated from shared build artifacts."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess

ROOT = Path(__file__).resolve().parent


def environment():
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("DYLD_", "AP7_", "EXP_CAPS", "MTL_"))}
    env["TMPDIR"] = str(ROOT / "tmp") + "/"
    env["CLANG_MODULE_CACHE_PATH"] = str(ROOT / "module-cache")
    return env


def bounded(command, env):
    process = subprocess.Popen(command, cwd=ROOT, env=env, start_new_session=True,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        output, _ = process.communicate(timeout=30)
        return process.returncode, output.decode(errors="replace"), False
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        output, _ = process.communicate()
        return process.returncode, output.decode(errors="replace"), True


def stop(reason):
    (ROOT / "STOP").write_text(reason + "\n")
    raise SystemExit("STOP: " + reason)


def stats(name):
    process = subprocess.run(["/usr/sbin/ioreg", "-l", "-w0"], capture_output=True,
                             text=True, timeout=10, check=True)
    text = "\n".join(s for s in process.stdout.splitlines() if "recoveryCount" in s) + "\n"
    (ROOT / f"{name}.log").write_text(text)
    print(text, end="", flush=True)
    counts = [int(n) for n in re.findall(r'"recoveryCount"\s*=\s*(\d+)', text)]
    times = [int(n) for n in re.findall(r'"lastRecoveryTime"\s*=\s*(\d+)', text)]
    if not counts or not times:
        stop("GPU health counters unavailable")
    return [counts, times]


def build():
    if (ROOT / "build-complete.json").exists():
        raise SystemExit("Build already completed; refusing to overwrite proof artifacts")
    flags = ["clang", "-Wall", "-Wextra", "-Werror", "-fobjc-arc", "-O2",
             "-framework", "Foundation", "-framework", "Metal"]
    commands = [flags + ["-dynamiclib", "-arch", "arm64", "-arch", "x86_64",
                         "apple7fix-lod.m", "-o", "libapple7fix-lod.dylib"],
                ["codesign", "--force", "--sign", "-", "libapple7fix-lod.dylib"],
                ["codesign", "--verify", "--strict", "libapple7fix-lod.dylib"],
                ["lipo", "libapple7fix-lod.dylib", "-verify_arch", "arm64"],
                ["lipo", "libapple7fix-lod.dylib", "-verify_arch", "x86_64"]]
    for arch in ("arm64", "x86_64"):
        for source, name in (("cap_exec_probe.m", "lod-exec"),
                             ("icb_probe.m", "icb"),
                             ("patch_regression-lod.m", "regression-lod"),
                             ("original-regression/patch_regression.m", "regression-existing")):
            commands.append(flags + ["-arch", arch, source, "-o", f"{name}-{arch}"])
    for i, command in enumerate(commands):
        rc, text, timeout = bounded(command, environment())
        (ROOT / f"build-{i}.log").write_text(text)
        print("BUILD", command, "exit=", rc, "timeout=", timeout, flush=True)
        print(text, end="", flush=True)
        if rc or timeout:
            raise SystemExit("Build failed; probes not launched")
    files = ["apple7fix-lod.m", "patch_regression-lod.m", "icb_probe.m",
             "cap_exec_probe.m", "run_lod_fix.py", "apple7fix.m",
             "original-regression/patch_regression.m", "libapple7fix-lod.dylib",
             "libapple7fix-shared.dylib"]
    for arch in ("arm64", "x86_64"):
        files += [f"{name}-{arch}" for name in ("lod-exec", "icb", "regression-lod", "regression-existing")]
    record = {"sw_vers": subprocess.check_output(["/usr/bin/sw_vers"], text=True, timeout=10),
              "sha256": {n: hashlib.sha256((ROOT/n).read_bytes()).hexdigest() for n in files}}
    (ROOT / "build-complete.json").write_text(json.dumps(record, indent=2) + "\n")


def probe(arch, kind, mode):
    name = f"{arch}-{kind}-{mode}"
    log = ROOT / f"{name}.log"
    if (ROOT / "STOP").exists():
        raise SystemExit("Prior STOP; no further workloads")
    if log.exists():
        raise SystemExit("Refusing repeat experiment: " + name)
    log.touch(exist_ok=False)
    before = stats(name + "-before-ioreg")
    if any(before[0]) or any(before[1]):
        stop("GPU recovery already recorded")
    env = environment()
    patchlog = ROOT / f"{name}-patch.log"
    env["AP7_LOG"] = str(patchlog)
    if mode.startswith("candidate"):
        env["DYLD_INSERT_LIBRARIES"] = str(ROOT / "libapple7fix-lod.dylib")
        if mode == "candidate-zero":
            env["AP7_LOD"] = "0"
        elif mode in ("candidate-on", "candidate-experimental"):
            env["AP7_LOD"] = "1"
        if mode == "candidate-experimental":
            env["AP7_MAX_FAMILY"] = "1009"
            env["AP7_METAL3"] = "1"
    elif mode == "safe":
        env["DYLD_INSERT_LIBRARIES"] = str(ROOT / "libapple7fix-shared.dylib")
    if kind == "mock":
        command = [str(ROOT / f"regression-lod-{arch}"), mode]
    elif kind == "existing":
        command = [str(ROOT / f"regression-existing-{arch}")]
    elif kind == "lod":
        command = [str(ROOT / f"lod-exec-{arch}"), "lod-query"]
    else:
        command = [str(ROOT / f"icb-{arch}")]
    print("RUN", name, flush=True)
    rc, text, timeout = bounded(command, env)
    log.write_text(text)
    print(text, end="", flush=True)
    try:
        after = stats(name + "-after-ioreg")
    except Exception as error:
        stop(f"GPU health unavailable after {name}: {error}")
    patch = patchlog.read_text() if patchlog.exists() else ""
    if patch:
        print("PATCH_LOG", patch, end="", flush=True)
    failures = []
    if rc or timeout:
        failures.append(f"exit={rc} timeout={timeout}")
    if before != after:
        failures.append("GPU recovery statistics changed")
    if kind == "mock" and f"LOD regression PASS mode={mode}" not in text:
        failures.append("mock PASS missing")
    if kind == "existing" and "PATCH regression PASS checks=38" not in text:
        failures.append("existing 38-check regression PASS missing")
    if kind in ("lod", "icb"):
        expected_lod = int(mode in ("candidate-on", "candidate-experimental"))
        getter = re.search(r"\blod=(\d+)", text) if kind == "lod" else re.search(r"supportsQueryTextureLOD=(\d+)", text)
        if not getter or int(getter.group(1)) != expected_lod:
            failures.append("unexpected LOD getter")
        required = "PASS fragment LOD queries with known derivatives" if kind == "lod" else "PASS CPU-encoded ICB compute dispatch full-readback=4"
        if required not in text:
            failures.append("checked GPU readback PASS missing")
        if mode.startswith("candidate"):
            installed = "installed supportsQueryTextureLOD patch AP7_LOD=1" in patch
            if installed != bool(expected_lod):
                failures.append("unexpected LOD installation log")
            if arch == "x86_64":
                if "missing hostSupportsFamily/supportsFamily; not installing" not in patch:
                    failures.append("x86 family fail-closed log missing")
                if not re.search(r"Apple9=0 Metal3=0", text):
                    failures.append("x86 family labels not fail-closed")
    record = {"architecture": arch, "kind": kind, "mode": mode, "exit": rc,
              "timeout": timeout, "before": before, "after": after,
              "assertion_failures": failures}
    (ROOT / f"{name}.json").write_text(json.dumps(record, indent=2) + "\n")
    print("RESULT", json.dumps(record), flush=True)
    if timeout or before != after:
        stop(name + ": unsafe GPU state")
    if failures:
        raise SystemExit(name + ": " + "; ".join(failures))


def run():
    if not (ROOT / "build-complete.json").exists():
        raise SystemExit("Build proof missing")
    for arch in ("arm64", "x86_64"):
        for mode in ("inherited", "owned", "missing-host"):
            probe(arch, "mock", mode)
        probe(arch, "existing", "baseline")
        modes = ("baseline", "candidate-unset", "candidate-zero", "candidate-on", "candidate-experimental")
        for mode in modes:
            probe(arch, "lod", mode)
        for mode in ("baseline", "safe", "candidate-experimental"):
            probe(arch, "icb", mode)


if __name__ == "__main__":
    if ROOT != Path("/Volumes/devbox/workspace/gpupatch/build/exp-caps-v2"):
        raise SystemExit("Run only in the authorized exp-caps-v2 directory")
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("build", "run"))
    args = parser.parse_args()
    os.chdir(ROOT)
    (ROOT / "tmp").mkdir(exist_ok=True)
    build() if args.action == "build" else run()
