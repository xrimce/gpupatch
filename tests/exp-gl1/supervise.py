import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys

ROOT = Path('/Volumes/devbox/workspace/gpupatch/build/exp-gl1')
os.chdir(ROOT)
name = sys.argv[1]
if name not in ('ssh', 'gui') or (ROOT/(name+'.log')).exists() or (ROOT/'STOP').exists():
    raise SystemExit('Invalid or repeated experiment / STOP')

def health(label):
    p = subprocess.run(['/usr/sbin/ioreg', '-l', '-w0'], capture_output=True,
                       text=True, timeout=10, check=True)
    text = '\n'.join(s for s in p.stdout.splitlines() if 'recoveryCount' in s)+'\n'
    (ROOT/(name+'-'+label+'-ioreg.log')).write_text(text)
    counts = [int(n) for n in re.findall(r'"recoveryCount"\s*=\s*(\d+)', text)]
    times = [int(n) for n in re.findall(r'"lastRecoveryTime"\s*=\s*(\d+)', text)]
    if not counts or not times or any(counts) or any(times):
        raise RuntimeError('GPU health unavailable or recovery recorded')
    return [counts, times]

before = health('before')
env = {k:v for k,v in os.environ.items() if not k.startswith(('DYLD_', 'AP7_', 'MTL_'))}
env['TMPDIR'] = str(ROOT/'tmp')+'/'
(ROOT/'tmp').mkdir(exist_ok=True)
p = subprocess.Popen([str(ROOT/'cgl_probe')], cwd=ROOT, env=env,
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
timeout = False
try:
    output, _ = p.communicate(timeout=30)
except subprocess.TimeoutExpired:
    timeout = True
    os.killpg(p.pid, signal.SIGKILL)
    output, _ = p.communicate()
(ROOT/(name+'.log')).write_bytes(output)
print(output.decode(errors='replace'), end='', flush=True)
try:
    after = health('after')
except Exception as error:
    (ROOT/'STOP').write_text(str(error)+'\n')
    raise
record = {'session':name, 'exit':p.returncode, 'timeout':timeout, 'before':before, 'after':after}
(ROOT/(name+'.json')).write_text(json.dumps(record, indent=2)+'\n')
print(json.dumps(record), flush=True)
if timeout or before != after:
    (ROOT/'STOP').write_text('timeout or GPU recovery\n')
    raise SystemExit(1)
