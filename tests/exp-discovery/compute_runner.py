import subprocess as sp, os, re, sys
def count():
    text=sp.check_output('/usr/sbin/ioreg -l -w0 | grep recoveryCount',shell=True,text=True,timeout=60)
    values=re.findall(r'"recoveryCount"\s*=\s*(\d+)',text)
    assert values
    return values
def pressure():
    return sp.check_output(['sysctl','-n','kern.memorystatus_vm_pressure_level'],text=True,timeout=60).strip()
for case in sys.argv[1:]:
    name='compute_'+case
    while os.path.exists(name+'.log'): name+='b'
    cmd=['./compute_main',case]
    if case=='build':cmd='clang++ -std=c++17 -O2 compute_main.mm -framework Foundation -framework Metal -framework MetalPerformanceShaders -o compute_main'.split()
    before=count()
    with open(name+'.log','x') as log:
        print(cmd,before,pressure(),file=log,flush=True)
        if case.startswith('alloc'):assert pressure()=='1'
        try:
            env=os.environ.copy()
            if case.endswith('Over'):env['MTL_DEBUG_LAYER']='1'
            rc=sp.run(cmd,stdout=log,stderr=sp.STDOUT,timeout=60,env=env).returncode
            print('rc',rc,file=log)
        finally:
            after=count()
            print('after',after,pressure(),file=log)
            assert before==after
    print(name,open(name+'.log').read()[:1800])
    if case.startswith('alloc') or case=='build':assert rc==0 and pressure()=='1'
