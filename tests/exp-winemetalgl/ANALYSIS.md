# WineMetalGL on wino, December 25, 2026

**Native OpenGL works through Metal on the Apple Paravirtual device.** The unmodified VM rendered a triangle with correct pixels. Wine 11.0 accepted the module, but Terminal automation timed out before prefix creation. WGL, presentation, WineD3D and RE6 remain unverified. No CrossOver installation, RE6 bottle change or system driver change occurred.

## Native evidence

On macOS 27.3.1 (26C91), I rebuilt the existing probe.cpp in a new audit directory. The arm64 executable links libwinemetalgl.dylib, libc++ and libSystem. It resolves GL functions through wmgl_get_proc_address. A 3.3 core request on a 64×64 pbuffer produced a 4.6 core context. The test checked framebuffer completeness, cleared an RGBA8 texture blue, drew a red GLSL triangle and called glFinish. It initialized all eight output bytes to 0xA5 before two glReadPixels calls.

| Measurement | Stock | With libapple7fix.dylib and AP7_MAX_FAMILY=1009 |
|---|---|---|
| Reported family / metal3 | 5 / 0 | 9 / 0 |
| Extension count | 166 | 167 |
| Center (32,32) RGBA | FF 00 00 FF | FF 00 00 FF |
| Corner (1,1) RGBA | 00 00 FF FF | 00 00 FF FF |
| GL error / process exit | 0 / 0 | 0 / 0 |
| recoveryCount before / after | 0 / 0 | 0 / 0 |

Both runs printed the same renderer, key extensions and readback. The probe filtered extension names, so the additional extension is unidentified. The family override provided no benefit for this draw. Leave it off, since advertising unsupported capabilities can select incompatible code paths.

	native.log
	winemetalgl:info: GPU Apple Paravirtual device
	winemetalgl:info: WineMetalGL core on Apple Paravirtual device
	renderer=Paravirtual device (WineMetalGL) vendor=WineMetalGL version=4.6.0 WineMetalGL 4.9.1 Core Profile
	GL_ARB_framebuffer_object
	GL_EXT_framebuffer_object
	GL_ARB_buffer_storage
	GL_ARB_compute_shader
	pixels=ff0000ff0000ffff error=0

## Sources and isolation

The shallow review-src checkout was cc5676b8ebc1062f92c34fc1b6b98c91f5d209ec. I checked README Quick Start, docs/building.md, docs/testing.md, docs/logging.md and both installers. The public latest-release API returned winemetalgl-4.9.1. Both staged packages identify commit 3fe8452e249204bbe490cfedf0008a47b5983192. I reused cached archives after checking SHA-256 against the API for WineMetalGL and existing Homebrew wine.json for Wine Stable 11.0_1. No global brew install was needed.

	f236395997ccda94a2ebe184b0fa2c23b1a64e926c004d8056cb9db7f943145b  winemetalgl-4.9.1-arm64-core.tar.gz
	76560ba6151833bd41e8f133792e4b1e43d67bd5675c18d71887ae8e47b9a2d2  winemetalgl-4.9.1-x86_64.tar.gz
	b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388  wine.tar.xz

Raw logs remain under /Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl/audit/ on wino. See native.log, patched.log, native-wmgl.log, patched-wmgl.log, apple7fix.log, cli.log, module.log and build-pe.log. check.py sets HOME, TMPDIR and WINEPREFIX locally, uses WINEMETALGL_LOG=info and a separate WINEMETALGL_LOG_FILE per run. It limits each child to 120 seconds and checks recoveryCount before and after. The offscreen probe needed no GUI. Final recoveryCount was zero.

## Wine stopping point and remaining work

The release installer matched review-src/scripts/install-wine-module.sh byte for byte. Its module-only run succeeded in the scratch x86_64 Wine tree. LLVM 15 built triangle.exe (PE32+ x86-64) without MinGW. The initial Terminal request expired after 20 seconds. launchctl asuser failed with “Operation not permitted”. A direct 75-second osascript retry timed out without producing wine-test.log or prefix/. No Wine GUI test started, so no WineMetalGL WGL log exists. The cause of the Terminal timeout is unknown.

Once the logged-in session accepts Terminal Apple events, run the following from the experiment root through the same SSH wrapper. The installer runs wineboot -i and sets opengl32=native. Allow a few minutes for setup and testing. Check wgl.log for WineMetalGL, little-endian words ff0000ff and ffff0000, error=0 and rc 0. Confirm the Metal device in wgl-wmgl.log. Stop on a timeout or recovery.

```sh
cd audit
cat >resume.sh <<'EOF'
set -e
export PATH="/opt/homebrew/bin:$PATH" WINEARCH=wow64
sh wine-test.sh
python3 check.py wgl "$PWD/Wine Stable.app/Contents/Resources/wine/bin/wine" "$PWD/triangle.exe"
EOF
python3 -c 'import subprocess,os;subprocess.run(["osascript","-e",f"tell application \"Terminal\" to do script \"cd {os.getcwd()} && sh resume.sh >resume.log 2>&1\""],check=True,timeout=75)'
```

## RE6 path, proposed only

After a separate authorized CrossOver reinstall, back up or clone the existing RE6 bottle. With the bottle stopped, the intended command from review-src is `./scripts/install-crossover.sh RE6 /Applications/CrossOver.app`. The script detects bottle architecture, installs the matching Unix module and core under ~/Library/Application Support/WineMetalGL by default, adds its Wine library directory to cxbottle.conf DllPath and stages forwarding opengl32.dll and winemetalgl.dll in system32 and, when present, syswow64. It sets opengl32=native. Check the installer’s CrossOver 27 Preview exception for builds that ignore DllPath and require app changes.

Switch the bottle from CX_GRAPHICS_BACKEND=dxvk to WineD3D with its OpenGL renderer. Ensure native DXVK D3D overrides no longer intercept the game. The OpenGL override alone leaves DXVK active. RE6 Direct3D calls would reach WineD3D, then forwarding opengl32.dll, winemetalgl.dll, winemetalgl.so and libwinemetalgl.dylib. The core translates GLSL through glslang and SPIRV-Cross to Metal shaders. This avoids Apple’s missing hardware GL context and removes DXVK/MoltenVK from the shader path. Reinstalling CrossOver supplies the runner to launch the bottle. The installer can stage bottle files without it.

Test the correct guest bitness, window presentation and a known black scene with logging enabled. Shader coverage, frame rate and game compatibility remain open. Restore the bottle backup to roll back the backend and DLL changes.

## Exact command record

The following SSH invocations are in execution order. They include failed launches and depend on the original cached inputs. This is a record, not a rerun script.

<details><summary>Commands and inline sources</summary>

```sh
devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
ls -la; sw_vers; /usr/sbin/ioreg -l -w0 | grep recoveryCount || :; for t in wine brew cmake python3; do command -v $t || :; done
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cat probe.cpp run30.py gui*.sh launch_gui.py native2.log; git -C src log -1 --oneline; git -C src remote -v; wc -l src/{README.md,docs/{building,testing,logging}.md}; ls 'Wine Stable.app/Contents/Resources/wine/bin'; brew list --cask | grep wine || :; command -v x86_64-w64-mingw32-gcc || :; find . -iname '*.exe' | head
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
git clone --depth 1 https://github.com/metalsharp/WineMetalGL.git review-src >clone-review.log 2>&1 || cat clone-review.log
curl -fsSL --max-time 25 https://api.github.com/repos/metalsharp/WineMetalGL/releases/latest -o latest-review.json || :
ls review-src; cat run.py; ls winemetalgl-4.9.1-x86_64; head -60 winemetalgl-4.9.1-x86_64/install-wine-module.sh; for t in zig lld-link llvm-dlltool; do which $t || :; done; cat wine.json | head -c 500; python3 -c 'import json;r=json.load(open("latest-review.json"));print(r["tag_name"],[(a["name"],a.get("digest")) for a in r["assets"]])'
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
shasum -a 256 *.tar.gz wine.tar.xz; python3 -c 'import json;print(json.load(open("wine.json"))["sha256"])'; ls winemetalgl*arm64-core; cd review-src; git rev-parse HEAD; sed -n '15,72p' README.md; grep -E '^#|cmake --preset|wine .*exe|WINEMETALGL_LOG[ =]|LOG_FILE' docs/{building,testing,logging}.md; head -32 scripts/install-crossover.sh; ls tests | grep wine; ls /opt/homebrew/opt | grep -E 'llvm|mingw|lld' || :
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
ls /opt/homebrew/opt/llvm/bin | grep -E 'lld|dlltool'; find /opt/homebrew -name lld-link 2>/dev/null | head; cat winemetalgl*arm64-core/STAGED-FROM.txt | head; head -55 review-src/docs/{building,testing}.md; ls -l ../libapple7fix.dylib; ls winemetalgl*arm64-core/lib; cat compile.log; grep -n 'WINEARCH|wineboot|wineserver' review-src/scripts/install-wine-module.sh
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
mkdir audit; cd audit; mkdir home; cp ../probe.cpp .; tar -xf ../wine.tar.xz; tar -xf ../winemetalgl-4.9.1-arm64-core.tar.gz; tar -xf ../winemetalgl-4.9.1-x86_64.tar.gz; ls; ls -l ../review-src/scripts/install-wine-module.sh; head -8 ../review-src/scripts/install-wine-module.sh; cat ../review-src/docs/logging.md | head -32; ls -l /opt/homebrew/opt/llvm@15/bin/lld-link
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit
sed "s|../libapple7fix|../../libapple7fix|;s/before=count()/before=count();assert before==['0']/" ../run.py > check.py
cat >stage.sh <<'EOF'
set -e
export PATH="/opt/homebrew/bin:$PATH" WINEARCH=wow64
W="$PWD/Wine Stable.app/Contents/Resources/wine"
A="$PWD/winemetalgl-4.9.1-arm64-core"
python3 check.py compile clang++ -std=c++17 -Wno-deprecated-declarations -I"$A/include" probe.cpp -L"$A/lib" -lwinemetalgl -Wl,-rpath,"$A/lib" -o probe
python3 check.py native ./probe
python3 check.py patched ./probe
python3 check.py version "$W/bin/wine" --version
python3 check.py install ./winemetalgl-4.9.1-x86_64/install-wine-module.sh "$W" "$PWD/prefix"
touch done
EOF
python3 -c 'import subprocess,os;subprocess.run(["osascript","-e",f"tell application \"Terminal\" to do script \"cd {os.getcwd()} && sh stage.sh >stage.log 2>&1\""],check=True,timeout=20)'
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; ls; tail -15 stage.log || :; /usr/sbin/ioreg -l -w0 | grep recoveryCount; ls /opt/homebrew/opt/llvm@15/bin/llvm-dlltool; ls -l ../review-src/scripts/install-wine-module.sh; cmp ../review-src/scripts/install-wine-module.sh winemetalgl-4.9.1-x86_64/install-wine-module.sh || :
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; ls; ps -axo comm | grep -E 'Terminal|UserNotification|osascript|tccd' || :; stat -f %Su /dev/console; if ! test -e stage.log; then mv stage.sh original.sh; sed '/check.py version/,$d' original.sh >offscreen.sh; nohup sh offscreen.sh >offscreen.log 2>&1 </dev/null & fi
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; tail -10 offscreen.log; grep -E 'device .*apple=|renderer=|pixels=|after|rc ' native.log patched.log; /usr/sbin/ioreg -l -w0 | grep recoveryCount; ls -l 'Wine Stable.app/Contents/Resources/wine/bin/wine'; ls -l ../review-src/tests/wine | head
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; sed '/check.py compile/,/check.py patched/d' original.sh >wine-test.sh; cat wine-test.sh; grep -E 'extensions=|apple7|context ' patched.log native.log; python3 -c 'import subprocess,os;subprocess.run(["launchctl","asuser",str(os.getuid()),"/usr/bin/osascript","-e",f"tell application \"Terminal\" to do script \"cd {os.getcwd()} && sh wine-test.sh >wine-test.log 2>&1\""],check=True,timeout=75)'
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; python3 -c 'import subprocess,os;subprocess.run(["osascript","-e",f"tell application \"Terminal\" to do script \"cd {os.getcwd()} && sh wine-test.sh >wine-test.log 2>&1\""],check=True,timeout=75)'
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; tail wine-test.log || :; cat > triangle.c <<'EOF'
typedef void *H;
#define api __declspec(dllimport)
api H CreateWindowExA(int,const char*,const char*,int,int,int,int,int,H,H,H,H);
api H GetDC(H);
api int ChoosePixelFormat(H,void*),SetPixelFormat(H,int,void*),wglMakeCurrent(H,H);
api H wglCreateContext(H);
api char *glGetString(int);
api void glClearColor(float,float,float,float),glClear(int),glViewport(int,int,int,int),glBegin(int),glEnd(void),glColor3f(float,float,float),glVertex2f(float,float),glReadPixels(int,int,int,int,int,int,void*);
api int glGetError(void);
api int printf(const char*,...),fflush(H);
api void ExitProcess(int);
void start(void){
 H w=CreateWindowExA(0,"STATIC","WGL",0x80000000,0,0,64,64,0,0,0,0), d=GetDC(w);
 unsigned char p[40]={40,0,1,0,36,0,0,0,0,32}; int i=ChoosePixelFormat(d,p);
 if(!w||!d||!i||!SetPixelFormat(d,i,p)||!wglMakeCurrent(d,wglCreateContext(d)))ExitProcess(2);
 printf("renderer=%s vendor=%s version=%s\n",glGetString(0x1f01),glGetString(0x1f00),glGetString(0x1f02));
 glViewport(0,0,64,64); glClearColor(0,0,1,1);glClear(0x4000);glBegin(4);glColor3f(1,0,0);glVertex2f(-.8,-.8);glVertex2f(.8,-.8);glVertex2f(0,.8);glEnd();
 unsigned a=0xa5a5a5a5,b=a; glReadPixels(32,32,1,1,0x1908,0x1401,&a); glReadPixels(1,1,1,1,0x1908,0x1401,&b); int e=glGetError();printf("little endian RGBA %08x %08x error=%d\n",a,b,e);fflush(0);ExitProcess(e||a!=0xff0000ff||b!=0xffff0000);
}
int _fltused;
EOF
cat >build-pe.sh <<'EOF'
set -e
export PATH=/opt/homebrew/opt/llvm@15/bin:$PATH TMPDIR="$PWD/" HOME="$PWD/home"
imports(){ name=$1; shift; printf '%s
' "LIBRARY $name.dll" EXPORTS "$@" >"$name.def"; llvm-dlltool -m i386:x86-64 -d "$name.def" -l "$name.lib"; }
imports user32 CreateWindowExA GetDC
imports kernel32 ExitProcess
imports gdi32 ChoosePixelFormat SetPixelFormat
imports msvcrt printf fflush
imports opengl32 wglMakeCurrent wglCreateContext glGetString glClearColor glClear glViewport glBegin glEnd glColor3f glVertex2f glReadPixels glGetError
clang -target x86_64-pc-windows-msvc -O2 -ffreestanding -c triangle.c -o triangle.obj
lld-link /entry:start /subsystem:console /nodefaultlib triangle.obj *.lib /out:triangle.exe
file triangle.exe
EOF
nohup sh build-pe.sh >build-pe.log 2>&1 </dev/null &
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; cat build-pe.log; ls *.log; /usr/sbin/ioreg -l -w0 | grep recoveryCount; grep -nE 'PREFIX|^if |^fi|wineboot' winemetalgl-4.9.1-x86_64/install-wine-module.sh | tail -35; cat native-wmgl.log | tail -7
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; ls wine-test.log || :; cat apple7fix.log; sed -n '173,202p' winemetalgl-4.9.1-x86_64/install-wine-module.sh; cat check.py; grep -n 'apple[6789]|Apple[6789]' ../review-src/src/core/gpu_family.h | head
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; if test -f wine-test.log; then tail wine-test.log; else
W="$PWD/Wine Stable.app/Contents/Resources/wine"
python3 check.py cli "$W/bin/wine" --version || :
python3 check.py module ./winemetalgl-4.9.1-x86_64/install-wine-module.sh "$W"
fi; /usr/sbin/ioreg -l -w0 | grep recoveryCount
REMOTE

devbox-profile work ssh -T wino -- /bin/sh -s <<'REMOTE'
set -e
D=/Volumes/devbox/workspace/gpupatch/build/exp-winemetalgl
mkdir -p "$D" && cd "$D"
cd audit; ls -d prefix wine-test.log done 2>/dev/null || :; cat offscreen.sh; otool -L probe; head -5 native.log; grep '^GL_' patched.log; cat winemetalgl-4.9.1-x86_64/STAGED-FROM.txt | head; /usr/sbin/ioreg -l -w0 | grep recoveryCount; git -C ../review-src rev-parse --is-shallow-repository
REMOTE
```
</details>
