"""Emit arm64 tail calls for the SDK's GL symbols supported by this core."""
import ctypes
import re
import sys
from pathlib import Path

sdk, core, out = map(Path, sys.argv[1:])
lib = ctypes.CDLL(str(core))
if lib.wmgl_initialize(1):
    sys.exit('WineMetalGL driver ABI 1 required')
resolve = lib.wmgl_get_proc_address
resolve.argtypes = [ctypes.c_char_p]
resolve.restype = ctypes.c_void_p
tbd = sdk / 'System/Library/Frameworks/OpenGL.framework/Versions/A/Libraries/libGL.tbd'
names = sorted(set(re.findall(r'_(gl[A-Z][A-Za-z0-9_]+)', tbd.read_text())))
exports = [name for name in names if resolve(name.encode())]
if 'glGetString' not in exports or 'glClear' not in exports:
    sys.exit('Missing required GL functions')
print(f'{len(exports)} of {len(names)} SDK GL symbols resolved by WineMetalGL')
with (out / 'entries.inc').open('w') as table, (out / 'gl.s').open('w') as asm:
    print('.text', file=asm)
    for i, name in enumerate(exports):
        print(f'"{name}",', file=table)
        # x16 is a scratch register. Leave integer, SIMD and stack arguments intact.
        print(f'''.globl _{name}
.p2align 2
_{name}:
    adrp x16, _entries@PAGE
    add x16, x16, _entries@PAGEOFF
    ldr x16, [x16, #{8*i}]
    br x16''', file=asm)
