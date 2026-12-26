#!/usr/bin/env python3
"""Launch an arm64 GLFW 3 client with WineMetalGL's native GLFW adapter."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile


def main():
    if len(sys.argv) < 2:
        sys.exit(f'Usage: {sys.argv[0]} /path/to/executable-or.app [args ...]')
    app = Path(sys.argv[1]).expanduser().absolute()
    if app.is_dir() and app.suffix == '.app':
        with (app / 'Contents/Info.plist').open('rb') as f:
            name = plistlib.load(f)['CFBundleExecutable']
        app = app / 'Contents/MacOS' / name
    if not app.is_file() or not os.access(app, os.X_OK):
        sys.exit(f'No executable at {app}')

    deps = subprocess.check_output(['/usr/bin/otool', '-arch', 'arm64', '-L', app], text=True)
    names = set(re.findall(r'^\s+(?:.*/)?(libglfw(?:\.3(?:\.\d+)*)?\.dylib) \(', deps, re.M))
    if len(names) != 1:
        sys.exit('Expected one dynamically linked GLFW 3 library in the arm64 executable.')
    root = Path(os.getenv('WMGL_DIR', '~/.local/share/winemetalgl/minecraft')).expanduser().resolve()
    for lib in ('libglfw.dylib', 'libglfw-real.dylib', 'libwmglhost.dylib', 'libwinemetalgl.dylib'):
        if not (root / lib).is_file():
            sys.exit(f'Missing {root / lib}. Set WMGL_DIR to the installed GLFW adapter directory.')

    # Only redirect the requested GLFW basename. dyld resolves @loader_path
    # relative to the adapter itself, where its real GLFW and GL stubs live.
    with tempfile.TemporaryDirectory(prefix='wmgl-') as tmp:
        (Path(tmp) / names.pop()).symlink_to(root / 'libglfw.dylib')
        old = os.environ.get('DYLD_LIBRARY_PATH')
        path = tmp + (':' + old if old else '')
        return subprocess.call([
            '/usr/bin/arch', '-arm64', '-e', 'DYLD_LIBRARY_PATH=' + path,
            app, *sys.argv[2:],
        ])


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))
