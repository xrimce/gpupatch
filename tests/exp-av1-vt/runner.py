import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys

ROOT = Path('/Volumes/devbox/workspace/gpupatch/build/exp-av1-vt')
FFMPEG = '/Users/runner/.dotnet/tools/ffmpeg'
os.chdir(ROOT)


def environment():
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(('DYLD_', 'AP7_', 'MTL_', 'VT_'))}
    env['TMPDIR'] = str(ROOT/'tmp')+'/'
    env['CLANG_MODULE_CACHE_PATH'] = str(ROOT/'module-cache')
    return env


def bounded(command, name, env=None, timeout=60):
    log = ROOT/(name+'.log')
    if log.exists() or (ROOT/'STOP').exists():
        raise SystemExit('STOP or prior result exists: '+name)
    log.touch(exist_ok=False)
    p = subprocess.Popen(command, cwd=ROOT, env=env or environment(), start_new_session=True,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    timed_out = False
    try:
        out, _ = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        os.killpg(p.pid, signal.SIGKILL)
        out, _ = p.communicate()
    log.write_bytes(out)
    print(out.decode(errors='replace'), end='', flush=True)
    record = {'command': command, 'exit': p.returncode, 'timeout': timed_out, 'log': log.name}
    (ROOT/(name+'.json')).write_text(json.dumps(record, indent=2)+'\n')
    if timed_out:
        stop(name+' timed out')
    return record


def stop(reason):
    (ROOT/'STOP').write_text(reason+'\n')
    raise SystemExit('STOP: '+reason)


def health(label):
    p = subprocess.run(['/usr/sbin/ioreg', '-l', '-w0'], capture_output=True,
                       text=True, timeout=15, check=True)
    text = '\n'.join(s for s in p.stdout.splitlines() if 'recoveryCount' in s)+'\n'
    (ROOT/(label+'.log')).write_text(text)
    print(text, end='', flush=True)
    counts = [int(n) for n in re.findall(r'"recoveryCount"\s*=\s*(\d+)', text)]
    times = [int(n) for n in re.findall(r'"lastRecoveryTime"\s*=\s*(\d+)', text)]
    if not counts or not times:
        stop('GPU counters unavailable')
    return [counts, times]


def build():
    flags = ['clang', '-Wall', '-Wextra', '-Werror', '-fobjc-arc', '-O2',
             '-framework', 'Foundation', '-framework', 'VideoToolbox',
             '-framework', 'CoreMedia', '-framework', 'CoreVideo']
    for arch in ('arm64', 'x86_64'):
        r = bounded(flags+['-arch', arch, 'vt_probe.m', '-o', 'vt_probe-'+arch], 'build-'+arch)
        if r['exit']:
            raise SystemExit('Build failed; no probes')


def sample():
    command = [FFMPEG, '-hide_banner', '-loglevel', 'error', '-nostdin',
               '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=15',
               '-frames:v', '15', '-c:v', 'libsvtav1', '-preset', '12', '-crf', '40',
               '-pix_fmt', 'yuv420p', '-f', 'ivf', 'sample.ivf']
    r = bounded(command, 'sample-av1', timeout=60)
    if r['exit']:
        raise SystemExit('Sample generation failed; no AV1 decode run')
    data = (ROOT/'sample.ivf').read_bytes()
    if not data.startswith(b'DKIF'):
        stop('Invalid AV1 IVF output')
    print('SAMPLE_SHA256', hashlib.sha256(data).hexdigest(), flush=True)


def probe(arch, mode, register=False):
    if (ROOT/'STOP').exists():
        raise SystemExit('STOP set; no workloads')
    name = arch+'-'+mode
    before = health(name+'-before')
    if any(before[0]) or any(before[1]):
        stop('GPU recovery already recorded')
    env = environment()
    if register:
        env['VT_PROBE_REGISTER_AV1'] = '1'
    args = [str(ROOT/('vt_probe-'+arch))]
    if mode != 'session':
        args.append(str(ROOT/'sample.ivf'))
    r = bounded(args, name, env=env, timeout=60)
    after = health(name+'-after')
    record = {'name': name, 'probe': r, 'before': before, 'after': after}
    (ROOT/(name+'-run.json')).write_text(json.dumps(record, indent=2)+'\n')
    if before != after:
        stop('GPU recovery statistics changed during '+name)


if __name__ == '__main__':
    (ROOT/'tmp').mkdir(exist_ok=True)
    action = sys.argv[1]
    if action == 'build':
        build()
    elif action == 'sample':
        sample()
    elif action == 'run':
        arch, mode = sys.argv[2:4]
        if arch not in ('arm64', 'x86_64') or mode not in ('session', 'decode'):
            raise SystemExit('Invalid arch/mode')
        probe(arch, mode, register=len(sys.argv) > 4 and sys.argv[4] == 'register')
    elif action == 'gui':
        other = ROOT/'gui-driver.log'
        if (ROOT/'gui.log').exists() or other.exists() or (ROOT/'STOP').exists():
            raise SystemExit('GUI run already exists or STOP set')
        before = health('gui-before')
        if any(before[0]) or any(before[1]):
            stop('GPU recovery already recorded')
        with other.open('xb') as out:
            p = subprocess.run([str(ROOT/'vt_probe-arm64'), str(ROOT/'sample.ivf')],
                               cwd=ROOT, env=environment(), stdout=out,
                               stderr=subprocess.STDOUT, timeout=60)
        after = health('gui-after')
        (ROOT/'gui.json').write_text(json.dumps({'exit':p.returncode,'before':before,'after':after}, indent=2)+'\n')
        if before != after:
            stop('GPU recovery changed during GUI run')
    else:
        raise SystemExit('Unknown action')
