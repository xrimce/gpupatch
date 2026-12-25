"""Build/run offscreen ANGLE tests only in this isolated experiment dir."""
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import subprocess
import urllib.request

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
root = Path.cwd()
env = dict(os.environ, TMPDIR=str(root), CLANG_MODULE_CACHE_PATH=str(root / "module-cache"),
           ANGLE_DEFAULT_PLATFORM="metal", MTL_SHADER_CACHE_DIR=str(root / "metal-cache"))
for key in list(env):
    if key.startswith("AP7_") or key == "DYLD_INSERT_LIBRARIES": env.pop(key)

headers = ["EGL/egl.h", "EGL/eglext.h", "EGL/eglplatform.h", "EGL/eglext_angle.h",
           "GLES3/gl3.h", "GLES3/gl3platform.h", "KHR/khrplatform.h"]
for name in headers:
    target = root / "include" / name
    if not target.exists():
        target.parent.mkdir(parents=True, exist_ok=True)
        url = "https://raw.githubusercontent.com/google/angle/chromium/6943/include/" + name
        with urllib.request.urlopen(url, timeout=15) as response: target.write_bytes(response.read())

results = []
for arch, libs in [("arm64", "mac-arm64"), ("x86_64", "mac-x64")]:
    command = ["/usr/bin/xcrun", "clang", "-Wall", "-Wextra", "-Werror", "-O2", "-arch", arch,
               "-Iinclude", "egl_metal_probe.c", "-L" + libs, "-lEGL", "-lGLESv2", "-o", "egl_metal_probe-" + arch]
    result = subprocess.run(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
    Path("build-" + arch + ".log").write_bytes(result.stdout)
    print("BUILD", arch, result.returncode, result.stdout.decode(errors="replace"), flush=True)
    if result.returncode: raise SystemExit(result.returncode)
    for es, surfaceless in [(3, False), (2, False), (3, True)]:
        name = "ssh-" + arch + "-es" + str(es) + ("-surfaceless" if surfaceless else "")
        command = [str(root / ("egl_metal_probe-" + arch)), str(es)] + (["surfaceless"] if surfaceless else [])
        stats = lambda: subprocess.check_output(["/usr/sbin/ioreg", "-l", "-w0"], text=True, timeout=30)
        before = stats(); Path(name + ".before-ioreg.log").write_text(before)
        try:
            result = subprocess.run(command, cwd=root / libs,
                                    env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
            output, code = result.stdout, result.returncode
        except subprocess.TimeoutExpired as exc: output, code = exc.stdout or b"", "TIMEOUT"
        Path(name + ".log").write_bytes(output)
        after = stats(); Path(name + ".after-ioreg.log").write_text(after)
        counts = lambda text: re.findall(r'"recoveryCount"=([0-9]+)', text)
        results.append(dict(name=name, command=command,
                            cwd=str(root / libs), exit=code, recoveryBefore=counts(before), recoveryAfter=counts(after)))
        Path("angle-results.json").write_text(json.dumps(results, indent=2))
        print("RUN", name, "exit", code, "recovery", counts(before), counts(after), flush=True)
        for line in output.decode(errors="replace").splitlines():
            if not line.startswith(("GL_EXTENSIONS=", "EGL display extensions:", "EGL client extensions:")):
                print(line, flush=True)
        if counts(before) != counts(after): raise SystemExit("GPU recovery changed; stopping")
