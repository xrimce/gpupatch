from pathlib import Path
import re,subprocess as sp
headers=Path('/Volumes/devbox/hwbt/KernelSrcWithBTAndAIM/TBKernel/artifacts/rotation1-vulkan/headers')
def count():
    line=sp.check_output('/usr/sbin/ioreg -l -w0 | grep recoveryCount',shell=True,text=True,timeout=60)
    n=re.findall(r'"recoveryCount"\s*=\s*(\d+)',line)
    assert n
    return n
def run(label,args):
    before=count()
    path=Path('vulkan_'+label+'.log')
    with path.open('w') as f:
        print(args,before,file=f,flush=True)
        try:
            rc=sp.run(args,stdout=f,stderr=sp.STDOUT,timeout=60).returncode
            print('rc',rc,file=f)
        finally:
            after=count()
            print('after',after,file=f)
            assert before==after
    text=path.read_text()
    print(label, text[:1400] if rc else '\n'.join(x for x in text.splitlines() if not x.startswith(('DEVICE_EXTENSION','INSTANCE_EXTENSION','F ')))[-1000:])
    return rc
old=Path('../exp-gl3/moltenvk-query.log').read_text()
dx=Path('../exp-cx/re6-fix/dxvk-debug.log').read_text(errors='replace')
enabled=set(re.findall(r'info:    (VK_\w+)\n',dx.split('Enabled device extensions:')[1].split('Device features:')[0]))
with open('vulkan_historical.log','w') as log:
    print(old,file=log)
    print('enabled',len(enabled),'missing',enabled-set(re.findall(r'DEVICE_EXTENSION (VK_\w+)',old)),file=log)
    for line in dx.splitlines():
        if line.startswith('info:') and re.search('Vulkan:|Heap|Memory Type|Size:|Flags:|Driver version|timelineSemaphore|tessellationShader|geometryShader|dualSrcBlend|VK_KHR_win32',line):print(line,file=log)
print(Path('vulkan_historical.log').read_text().split('enabled')[-1][:850])
h=(headers/'vulkan/vulkan_core.h').read_text()
with open('vulkan_fields.inc','w') as f:
    for ty,var in [('Features','features.features'),('Vulkan12Features','v12'),('DescriptorIndexingFeatures','indexing'),('FloatControlsProperties','fc'),('Robustness2FeaturesEXT','rob'),('MeshShaderFeaturesEXT','mesh'),('RayTracingPipelineFeaturesKHR','rt'),('CooperativeMatrixFeaturesKHR','coop'),('DescriptorBufferFeaturesEXT','db')]:
        body=h.split('typedef struct VkPhysicalDevice'+ty+' {')[1].split('}')[0]
        for field in re.findall(r'(?:VkBool32|VkShaderFloatControlsIndependence)\s+(\w+);',body):
            print('if(show) printf("F '+var+'.'+field+'=%u\\n",unsigned('+var+'.'+field+'));',file=f)
libs={'cx':Path('/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/lib64/libMoltenVK.dylib'),'brew':Path('/opt/homebrew/lib/libMoltenVK.dylib'),'swift':Path('/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/Current/Libraries/libvk_swiftshader.dylib')}
for name,lib in libs.items():
    if not lib.exists():
        Path('vulkan_'+name+'_absent.log').write_text(str(lib)+' not found\n');continue
    arch='x86_64' if name=='cx' else 'arm64'
    exe='./vulkan_'+name
    if run(name+'_build',['clang++','-std=c++17','-arch',arch,'-I'+str(headers),'vulkan_probe.cpp','-o',exe]):continue
    for case in ['inventory','timeline','sub','half','timestamp','sparse']:
        rc=run(name+'_'+case,[exe,str(lib),case])
        if case=='inventory' and rc:break
