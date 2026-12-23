"""One isolated probe invocation, bounded execution and GPU recovery snapshots."""
import json
import os
from pathlib import Path
import re
import resource
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
os.chdir(ROOT)
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
mode, profile = sys.argv[1:]
if mode not in {"dump", "parallel", "indirect", "classic", "direct"}:
    raise SystemExit("unknown experiment")
if profile not in {"baseline", "expanded"}:
    raise SystemExit("unknown profile")
stem = ROOT / f"{profile}-{mode}"
log = Path(str(stem) + ".log")
if log.exists():
    raise SystemExit(f"refusing repeated experiment: {log}")


def snapshot(suffix):
    result = subprocess.run(
        "/usr/sbin/ioreg -l -w0 | grep recoveryCount",
        shell=True, capture_output=True, text=True, timeout=10,
    )
    Path(str(stem) + f".{suffix}-ioreg.log").write_text(result.stdout + result.stderr)
    counts = [int(v) for v in re.findall(r'"?recoveryCount"?\s*=\s*(\d+)', result.stdout)]
    if result.returncode or not counts:
        raise RuntimeError(f"cannot establish GPU recovery counters: {result.stdout[-1000:]} {result.stderr}")
    print(f"{suffix} recoveryCount={counts}", flush=True)
    return counts


before = snapshot("before")
env = os.environ.copy()
for key in list(env):
    if key.startswith("AP7_") or key == "DYLD_INSERT_LIBRARIES":
        env.pop(key)
env["TMPDIR"] = str(ROOT) + "/"
if profile == "expanded":
    env.update(DYLD_INSERT_LIBRARIES=str(ROOT / "libapple7fix-exp.dylib"),
               AP7_MAX_FAMILY="1009", AP7_METAL3="1", AP7_LOG=str(stem) + ".patch.log")
status = {"mode": mode, "profile": profile, "before": before, "timeout": False}
try:
    with log.open("x") as output:
        try:
            result = subprocess.run([str(ROOT / "expmesh_probe"), mode], env=env,
                                    stdout=output, stderr=subprocess.STDOUT, timeout=30)
            status["returncode"] = result.returncode
        except subprocess.TimeoutExpired:
            status.update(timeout=True, returncode=None)
finally:
    after = snapshot("after")
    status["after"] = after
    Path(str(stem) + ".json").write_text(json.dumps(status, indent=2) + "\n")
print(json.dumps(status), flush=True)
text = log.read_text(errors="replace")
print(text if len(text) <= 3500 else text[:1400] + "\n[full output retained]\n" + text[-1400:])
if before != after:
    raise SystemExit("GPU recovery counters changed; stop further experiments")
