import subprocess as sp,sys,re,pathlib
def count():
    line=sp.check_output('/usr/sbin/ioreg -l -w0 | grep recoveryCount',shell=True,text=True,timeout=60)
    n=re.findall(r'"recoveryCount"\s*=\s*(\d+)',line)
    assert n
    return n
for case in sys.argv[1:]:
    name='matrix_'+case
    while pathlib.Path(name+'.log').exists():name+='b'
    cmd=['./matrix_main',case]
    if case=='build':cmd='clang++ -std=c++17 -O2 matrix_main.mm -framework Foundation -framework Metal -framework MetalPerformanceShaders -o matrix_main'.split()
    before=count()
    with open(name+'.log','x') as log:
        print(cmd,before,file=log,flush=True)
        try:
            rc=sp.run(cmd,stdout=log,stderr=sp.STDOUT,timeout=60).returncode
            print('rc',rc,file=log)
        finally:
            after=count()
            print('after',after,file=log)
            assert before==after
    text=pathlib.Path(name+'.log').read_text()
    print(name,text[:750])
    if re.search(r'GPU (?:hang|hung|timeout)|IOAF code 2|MTLCommandBufferErrorTimeout',text,re.I) or rc==88:sys.exit(88)
    if case in ('build','nested2') and rc:sys.exit(1)
