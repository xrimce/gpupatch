"""Run inside build/exp-deviceinfo-v2 on the Mac; writes only to cwd."""
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import subprocess

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
root = Path.cwd()
env = dict(os.environ, TMPDIR=str(root), CLANG_MODULE_CACHE_PATH=str(root / "module-cache"))
for key in list(env):
    if key.startswith("AP7_") or key == "DYLD_INSERT_LIBRARIES":
        env.pop(key)
results = []


def stats():
    return subprocess.check_output(["/usr/sbin/ioreg", "-l", "-w0"], text=True, timeout=30)


def run(name, command, overrides=None):
    e = dict(env, AP7_LOG=str(root / (name + ".patch.log")))
    e.update(overrides or {})
    before = stats()
    Path(name + ".before-ioreg.log").write_text(before)
    try:
        r = subprocess.run(command, env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        output, code = r.stdout, r.returncode
    except subprocess.TimeoutExpired as exc:
        output, code = exc.stdout or b"", "TIMEOUT"
    Path(name + ".log").write_bytes(output)
    after = stats()
    Path(name + ".after-ioreg.log").write_text(after)
    counts = lambda text: re.findall(r'"recoveryCount"=(\d+)', text)
    item = dict(name=name, command=command, exit=code, recoveryBefore=counts(before),
                recoveryAfter=counts(after), env=overrides or {})
    results.append(item)
    Path("results.json").write_text(json.dumps(results, indent=2))
    print(name, "exit", code, "recovery", counts(before), counts(after), flush=True)
    text = output.decode(errors="replace")
    for line in text.splitlines():
        if line.startswith(("supportsFamily ", "BASIC ", "device=", "PATCH ", "X86 INFO ")):
            print(line, flush=True)
    if code != 0 or not counts(before) or counts(before) != counts(after):
        raise RuntimeError(name + " failed: " + text[-4000:])
    return text


def build(name, args):
    return run(name, ["/usr/bin/xcrun", "clang", "-Wall", "-Wextra", "-Werror", "-O2"] + args)


arc = ["-fobjc-arc", "-framework", "Foundation", "-framework", "Metal"]
build("build-library", arc + ["-dynamiclib", "-arch", "arm64", "-arch", "arm64e", "-arch", "x86_64",
                              "apple7fix-x86.m", "-o", "libapple7fix-x86.dylib"])
run("sign-library", ["/usr/bin/codesign", "--force", "--sign", "-", "libapple7fix-x86.dylib"])
run("verify-signature", ["/usr/bin/codesign", "--verify", "--strict", "libapple7fix-x86.dylib"])
for arch in ["arm64", "arm64e", "x86_64"]:
    run("verify-" + arch, ["/usr/bin/lipo", "libapple7fix-x86.dylib", "-verify_arch", arch])
build("build-logic", ["-std=c11", "x86_info_logic_test.c", "-o", "logic-test"])
run("logic", ["./logic-test"])
for arch in ["arm64", "x86_64"]:
    build("build-regression-" + arch, arc + ["-arch", arch, "x86_candidate_regression.m", "-o", "regression-" + arch])
    run("regression-" + arch, ["./regression-" + arch], {"AP7_X86_INFO_HOST": "1"})
    build("build-device-" + arch, arc + ["-arch", arch, "apple7test.m", "-o", "device-" + arch])
build("build-render-x86", arc + ["-arch", "x86_64", "metal3render_test.m", "-o", "render-x86"])
build("build-shared-library", arc + ["-dynamiclib", "-arch", "arm64", "apple7fix-shared.m", "-o", "libshared.dylib"])
run("sign-shared", ["/usr/bin/codesign", "--force", "--sign", "-", "libshared.dylib"])

candidate = {"DYLD_INSERT_LIBRARIES": str(root / "libapple7fix-x86.dylib")}
on = dict(candidate, AP7_X86_INFO_HOST="1", AP7_MAX_FAMILY="1009", AP7_METAL3="1")
off = dict(candidate, AP7_MAX_FAMILY="1009", AP7_METAL3="1")


def family(text, name):
    match = re.search(r"^supportsFamily\s+" + name + r"\s+\(\d+\): (YES|no)", text, re.M)
    if not match:
        raise AssertionError("Missing family: " + name)
    return match.group(1) == "YES"


enabled = run("x86-on", ["./device-x86_64"], on)
disabled = run("x86-off", ["./device-x86_64"], off)
safe = run("x86-safe-cap", ["./device-x86_64"], dict(candidate, AP7_X86_INFO_HOST="1", AP7_METAL3="1"))
future = run("x86-future-cap", ["./device-x86_64"], dict(on, AP7_MAX_FAMILY="1011"))
for text in [enabled, future]:
    assert all(family(text, "Apple" + str(n)) for n in range(1, 10))
    assert not any(family(text, name) for name in ["Apple10", "Apple11", "Metal3", "Metal4"])
for text in [disabled, safe]:
    assert family(text, "Apple5") and not family(text, "Apple9") and not family(text, "Metal3")
run("x86-triangle", ["./render-x86"], on)
native = run("arm-on", ["./device-arm64"], on)
native_without_gate = run("arm-off", ["./device-arm64"], off)
native_shared = run("arm-shared", ["./device-arm64"], dict(off, DYLD_INSERT_LIBRARIES=str(root / "libshared.dylib")))
assert family(native, "Apple9") and family(native, "Metal3")
assert native == native_without_gate == native_shared, "Native output changed"
Path("assertions.log").write_text("PASS: x86 gate, safe cap, future bounds, Metal3 denial; ARM output byte-identical to shared\n")
manifest = {"os": subprocess.check_output(["/usr/bin/sw_vers"], text=True, timeout=30), "files": {}}
for p in sorted(root.iterdir()):
    if p.is_file() and p.name != "manifest.json":
        manifest["files"][p.name] = {"bytes": p.stat().st_size, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()}
Path("manifest.json").write_text(json.dumps(manifest, indent=2))
print("CANDIDATE VALIDATION PASS", flush=True)
