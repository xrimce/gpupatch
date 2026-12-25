import subprocess as sp, sys, re
def count():
    line=sp.check_output('/usr/sbin/ioreg -l -w0 | grep recoveryCount',shell=True,text=True,timeout=60)
    return re.findall(r'"recoveryCount"\s*=\s*(\d+)',line)
def run(name,*args):
    before=count()
    assert before
    import os
    while os.path.exists(name+'.log'): name+='b'
    with open(name+'.log','x') as f:
        print(args,before,file=f,flush=True)
        try:
            rc=sp.run(args,stdout=f,stderr=sp.STDOUT,timeout=60).returncode
        finally:
            after=count()
            print('after',after,file=f)
            assert before==after
        print('rc',rc,file=f)
    print(open(name+'.log').read()[-1600:])
    return rc
for test in sys.argv[1:]:
    if test in ['video','gpu']:
        assert not run('build-'+test,'clang','-fobjc-arc','-Wno-deprecated-declarations',test+'.m','-o',test,*sum((['-framework',x] for x in 'Foundation Metal AVFoundation CoreMedia CoreVideo VideoToolbox'.split()),[]))
    elif test in ['av1','hevc']:
        import os
        if not os.path.exists(test+'.mp4'):
            assert not run('gen-'+test,'ffmpeg','-loglevel','error','-f','lavfi','-i','testsrc2=s=320x240:r=15','-frames:v','15','-c:v',*(['libsvtav1','-preset','10'] if test=='av1' else ['hevc_videotoolbox','-tag:v','hvc1']),test+'.mp4')
        for mode in ['require','disable','allow']:
            run(test+'-'+mode,'./video',test+'.mp4',mode)
    elif test=='ane':
        run(test,'sh','-c',"/usr/sbin/ioreg -p IOService | grep -Ei 'Apple.*ANE[0-9@ ]|NeuralEngine|ANEAccelerator|ane@'")
    else:
        run(test,'./gpu',test)
