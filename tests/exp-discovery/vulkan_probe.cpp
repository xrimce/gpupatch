#define VK_NO_PROTOTYPES
#include <vulkan/vulkan_core.h>
#include <dlfcn.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <algorithm>
#include <chrono>
#define OK(call) do { auto status=(call); if(status!=VK_SUCCESS){printf("%s VkResult=%d\n",#call,status);return 2;} } while(0)
#define GET(name) auto name=(PFN_##name)g(inst,#name);if(!name){puts("missing " #name);return 3;}
#define TEST(x) (!strcmp(argv[2],#x))
#define VER(x) VK_VERSION_MAJOR(x),VK_VERSION_MINOR(x),VK_VERSION_PATCH(x)
template<class T,class U> void link(T &a,U &b){b.pNext=a.pNext;a.pNext=&b;}
int main(int argc,char **argv){
 setbuf(stdout,nullptr);bool show=TEST(inventory);
 auto lib=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!lib){puts(dlerror());return 1;}
 auto g=(PFN_vkGetInstanceProcAddr)dlsym(lib,"vkGetInstanceProcAddr");
 if(!g)g=(PFN_vkGetInstanceProcAddr)dlsym(lib,"vk_icdGetInstanceProcAddr");if(!g)return 1;
 VkInstance inst=nullptr;uint32_t version=VK_API_VERSION_1_0,n=0;
 auto ver=(PFN_vkEnumerateInstanceVersion)g(nullptr,"vkEnumerateInstanceVersion");if(ver)OK(ver(&version));
 GET(vkEnumerateInstanceExtensionProperties);GET(vkCreateInstance);
 OK(vkEnumerateInstanceExtensionProperties(nullptr,&n,nullptr));std::vector<VkExtensionProperties> ie(n);OK(vkEnumerateInstanceExtensionProperties(nullptr,&n,ie.data()));
 printf("instance=%u.%u.%u extensions=%u\n",VER(version),n);if(show)for(auto &x:ie)printf("INSTANCE_EXTENSION %s %u\n",x.extensionName,x.specVersion);
 VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};app.apiVersion=std::min(version,VK_API_VERSION_1_3);
 VkInstanceCreateInfo ci{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};ci.pApplicationInfo=&app;OK(vkCreateInstance(&ci,nullptr,&inst));
 GET(vkEnumeratePhysicalDevices);GET(vkEnumerateDeviceExtensionProperties);GET(vkGetPhysicalDeviceProperties2);GET(vkGetPhysicalDeviceFeatures2);GET(vkGetPhysicalDeviceMemoryProperties);GET(vkGetPhysicalDeviceQueueFamilyProperties);GET(vkGetPhysicalDeviceProperties);
 OK(vkEnumeratePhysicalDevices(inst,&n,nullptr));printf("devices=%u\n",n);if(!n)return 1;std::vector<VkPhysicalDevice> devices(n);OK(vkEnumeratePhysicalDevices(inst,&n,devices.data()));auto phy=devices[0];
 OK(vkEnumerateDeviceExtensionProperties(phy,nullptr,&n,nullptr));std::vector<VkExtensionProperties> ex(n);OK(vkEnumerateDeviceExtensionProperties(phy,nullptr,&n,ex.data()));
 if(show)for(auto &x:ex)printf("DEVICE_EXTENSION %s %u\n",x.extensionName,x.specVersion);
 auto has=[&](const char *s){for(auto &x:ex)if(!strcmp(s,x.extensionName))return true;return false;};
 VkPhysicalDeviceProperties2 props{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};auto &p=props.properties;vkGetPhysicalDeviceProperties(phy,&p);
 bool core=p.apiVersion>=VK_API_VERSION_1_2;
 VkPhysicalDeviceSubgroupProperties sg{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES};link(props,sg);
 VkPhysicalDeviceDriverProperties dr{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};if(core||has("VK_KHR_driver_properties"))link(props,dr);
 VkPhysicalDeviceFloatControlsProperties fc{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES};if(core||has("VK_KHR_shader_float_controls"))link(props,fc);
 vkGetPhysicalDeviceProperties2(phy,&props);auto cv=dr.conformanceVersion;
 printf("device=%s api=%u.%u.%u driver=%u (%u.%u.%u) vendor=%#x id=%#x type=%d extensions=%u\n",p.deviceName,VER(p.apiVersion),p.driverVersion,VER(p.driverVersion),p.vendorID,p.deviceID,p.deviceType,n);
 printf("driver=%s %s conformance=%u.%u.%u.%u subgroup=%u stages=%#x ops=%#x quadAll=%u period=%g\n",dr.driverName,dr.driverInfo,cv.major,cv.minor,cv.subminor,cv.patch,sg.subgroupSize,sg.supportedStages,sg.supportedOperations,sg.quadOperationsInAllStages,p.limits.timestampPeriod);
 VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};
 VkPhysicalDeviceVulkan12Features v12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};if(core)link(features,v12);
 VkPhysicalDeviceDescriptorIndexingFeatures indexing{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_FEATURES};if(!core&&has("VK_EXT_descriptor_indexing"))link(features,indexing);
 VkPhysicalDeviceShaderFloat16Int8Features fp{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT16_INT8_FEATURES};if(!core&&has("VK_KHR_shader_float16_int8"))link(features,fp);
 VkPhysicalDeviceTimelineSemaphoreFeatures tl{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES};if(!core&&has("VK_KHR_timeline_semaphore"))link(features,tl);
 VkPhysicalDeviceRobustness2FeaturesEXT rob{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ROBUSTNESS_2_FEATURES_EXT};if(has("VK_EXT_robustness2"))link(features,rob);
 VkPhysicalDeviceMeshShaderFeaturesEXT mesh{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MESH_SHADER_FEATURES_EXT};if(has("VK_EXT_mesh_shader"))link(features,mesh);
 VkPhysicalDeviceRayTracingPipelineFeaturesKHR rt{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_PIPELINE_FEATURES_KHR};if(has("VK_KHR_ray_tracing_pipeline"))link(features,rt);
 VkPhysicalDeviceCooperativeMatrixFeaturesKHR coop{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_COOPERATIVE_MATRIX_FEATURES_KHR};if(has("VK_KHR_cooperative_matrix"))link(features,coop);
 VkPhysicalDeviceDescriptorBufferFeaturesEXT db{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_BUFFER_FEATURES_EXT};if(has("VK_EXT_descriptor_buffer"))link(features,db);
 vkGetPhysicalDeviceFeatures2(phy,&features);
 #include "vulkan_fields.inc"
 bool timeline=core?v12.timelineSemaphore:tl.timelineSemaphore,half=core?v12.shaderFloat16:fp.shaderFloat16;
 printf("timeline=%d fp16=%d int8=%u sparse=%u residency2D=%u\n",timeline,half,core?v12.shaderInt8:fp.shaderInt8,features.features.sparseBinding,features.features.sparseResidencyImage2D);
 VkPhysicalDeviceMemoryProperties mem;vkGetPhysicalDeviceMemoryProperties(phy,&mem);
 if(show){for(uint32_t i=0;i<mem.memoryHeapCount;i++)printf("heap %u %llu flags=%#x\n",i,mem.memoryHeaps[i].size,mem.memoryHeaps[i].flags);for(uint32_t i=0;i<mem.memoryTypeCount;i++)printf("type %u heap=%u flags=%#x\n",i,mem.memoryTypes[i].heapIndex,mem.memoryTypes[i].propertyFlags);}
 vkGetPhysicalDeviceQueueFamilyProperties(phy,&n,nullptr);std::vector<VkQueueFamilyProperties> queues(n);vkGetPhysicalDeviceQueueFamilyProperties(phy,&n,queues.data());uint32_t q=n;
 for(uint32_t i=0;i<n;i++){auto a=queues[i];if(show)printf("queue=%u flags=%#x count=%u timestampBits=%u\n",i,a.queueFlags,a.queueCount,a.timestampValidBits);if(q==n&&(a.queueFlags&VK_QUEUE_COMPUTE_BIT))q=i;}
 if(show)return 0;
 if(TEST(sparse)){GET(vkGetPhysicalDeviceSparseImageFormatProperties);vkGetPhysicalDeviceSparseImageFormatProperties(phy,VK_FORMAT_R8G8B8A8_UNORM,VK_IMAGE_TYPE_2D,VK_SAMPLE_COUNT_1_BIT,VK_IMAGE_USAGE_SAMPLED_BIT,VK_IMAGE_TILING_OPTIMAL,&n,nullptr);printf("sparse RGBA8 formats=%u\n",n);return 0;}
 if(q==n)return 1;auto bits=queues[q].timestampValidBits;
 if((TEST(timeline)&&!timeline)||(TEST(half)&&!half)||(TEST(timestamp)&&!bits)||(TEST(sub)&&(!(sg.supportedStages&VK_SHADER_STAGE_COMPUTE_BIT)||(sg.supportedOperations&24)!=24||sg.subgroupSize>32||sg.subgroupSize<2))){puts("SKIP unsupported");return 0;}
 GET(vkCreateDevice);GET(vkGetDeviceProcAddr);float pr=1;VkDeviceQueueCreateInfo qi{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};qi.queueFamilyIndex=q;qi.queueCount=1;qi.pQueuePriorities=&pr;
 VkDeviceCreateInfo di{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};di.queueCreateInfoCount=1;di.pQueueCreateInfos=&qi;
 std::vector<const char*> ext;if(has("VK_KHR_portability_subset"))ext.push_back("VK_KHR_portability_subset");
 if(TEST(timeline)){tl.timelineSemaphore=1;tl.pNext=nullptr;di.pNext=&tl;if(!core)ext.push_back("VK_KHR_timeline_semaphore");}
 if(TEST(half)){fp.shaderFloat16=1;fp.shaderInt8=0;fp.pNext=nullptr;di.pNext=&fp;if(!core)ext.push_back("VK_KHR_shader_float16_int8");}
 di.enabledExtensionCount=ext.size();di.ppEnabledExtensionNames=ext.data();VkDevice dev;OK(vkCreateDevice(phy,&di,nullptr,&dev));
 if(TEST(timeline)){
  GET(vkCreateSemaphore);auto signal=(PFN_vkSignalSemaphore)vkGetDeviceProcAddr(dev,core?"vkSignalSemaphore":"vkSignalSemaphoreKHR");auto wait=(PFN_vkWaitSemaphores)vkGetDeviceProcAddr(dev,core?"vkWaitSemaphores":"vkWaitSemaphoresKHR");auto read=(PFN_vkGetSemaphoreCounterValue)vkGetDeviceProcAddr(dev,core?"vkGetSemaphoreCounterValue":"vkGetSemaphoreCounterValueKHR");if(!signal||!wait||!read)return 3;
  VkSemaphoreTypeCreateInfo type{VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO,nullptr,VK_SEMAPHORE_TYPE_TIMELINE,0};VkSemaphoreCreateInfo sc{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,&type};VkSemaphore sem;OK(vkCreateSemaphore(dev,&sc,nullptr,&sem));
  for(uint64_t v=1;v<=2;v++){VkSemaphoreSignalInfo si{VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO,nullptr,sem,v};OK(signal(dev,&si));VkSemaphoreWaitInfo wi{VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,nullptr,0,1,&sem,&v};OK(wait(dev,&wi,1000000000));uint64_t value=UINT64_MAX;OK(read(dev,sem,&value));printf("signal=%llu wait=0 counter=%llu\n",v,value);if(value!=v)return 4;}return 0;
 }
 GET(vkGetDeviceQueue);GET(vkCreateCommandPool);GET(vkAllocateCommandBuffers);GET(vkBeginCommandBuffer);GET(vkEndCommandBuffer);GET(vkQueueSubmit);GET(vkQueueWaitIdle);
 VkQueue queue;vkGetDeviceQueue(dev,q,0,&queue);VkCommandPool pool;VkCommandPoolCreateInfo pci{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,nullptr,0,q};OK(vkCreateCommandPool(dev,&pci,nullptr,&pool));VkCommandBuffer cb;VkCommandBufferAllocateInfo ai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,nullptr,pool,VK_COMMAND_BUFFER_LEVEL_PRIMARY,1};OK(vkAllocateCommandBuffers(dev,&ai,&cb));VkCommandBufferBeginInfo bi{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};OK(vkBeginCommandBuffer(cb,&bi));
 GET(vkCreateBuffer);GET(vkGetBufferMemoryRequirements);GET(vkAllocateMemory);GET(vkBindBufferMemory);GET(vkMapMemory);
 VkBufferCreateInfo bc{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};bc.size=1048576;bc.usage=VK_BUFFER_USAGE_TRANSFER_DST_BIT|VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;VkBuffer buffer;OK(vkCreateBuffer(dev,&bc,nullptr,&buffer));VkMemoryRequirements req;vkGetBufferMemoryRequirements(dev,buffer,&req);uint32_t m=0;while(m<mem.memoryTypeCount&&(!(req.memoryTypeBits&(1u<<m))||(mem.memoryTypes[m].propertyFlags&6)!=6))m++;if(m==mem.memoryTypeCount)return 5;
 VkMemoryAllocateInfo ma{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,nullptr,req.size,m};VkDeviceMemory allocation;OK(vkAllocateMemory(dev,&ma,nullptr,&allocation));OK(vkBindBufferMemory(dev,buffer,allocation,0));void *ptr;OK(vkMapMemory(dev,allocation,0,bc.size,0,&ptr));memset(ptr,255,bc.size);auto out=(uint32_t*)ptr;VkQueryPool queries;
 if(TEST(timestamp)){
  GET(vkCreateQueryPool);GET(vkCmdResetQueryPool);GET(vkCmdWriteTimestamp);GET(vkCmdFillBuffer);VkQueryPoolCreateInfo qc{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO};qc.queryType=VK_QUERY_TYPE_TIMESTAMP;qc.queryCount=2;OK(vkCreateQueryPool(dev,&qc,nullptr,&queries));vkCmdResetQueryPool(cb,queries,0,2);vkCmdWriteTimestamp(cb,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,queries,0);vkCmdFillBuffer(cb,buffer,0,bc.size,0x12345678);vkCmdWriteTimestamp(cb,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,queries,1);
 }else{
  GET(vkCreateShaderModule);GET(vkCreateDescriptorSetLayout);GET(vkCreatePipelineLayout);GET(vkCreateComputePipelines);GET(vkCreateDescriptorPool);GET(vkAllocateDescriptorSets);GET(vkUpdateDescriptorSets);GET(vkCmdBindPipeline);GET(vkCmdBindDescriptorSets);GET(vkCmdDispatch);
  FILE *file=fopen(TEST(sub)?"vulkan_sub.spv":"vulkan_half.spv","rb");if(!file)return 1;uint32_t code[4096];size_t len=fread(code,1,sizeof(code),file);VkShaderModuleCreateInfo sm{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,nullptr,0,len,code};VkShaderModule module;OK(vkCreateShaderModule(dev,&sm,nullptr,&module));
  VkDescriptorSetLayoutBinding binding{0,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,VK_SHADER_STAGE_COMPUTE_BIT};VkDescriptorSetLayoutCreateInfo lc{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,nullptr,0,1,&binding};VkDescriptorSetLayout layout;OK(vkCreateDescriptorSetLayout(dev,&lc,nullptr,&layout));VkPipelineLayoutCreateInfo pc{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,nullptr,0,1,&layout};VkPipelineLayout pl;OK(vkCreatePipelineLayout(dev,&pc,nullptr,&pl));
  VkComputePipelineCreateInfo cp{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};cp.layout=pl;cp.stage={VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,nullptr,0,VK_SHADER_STAGE_COMPUTE_BIT,module,"main"};VkPipeline pipe;OK(vkCreateComputePipelines(dev,nullptr,1,&cp,nullptr,&pipe));
  VkDescriptorPoolSize sz{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1};VkDescriptorPoolCreateInfo dc{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,nullptr,0,1,1,&sz};VkDescriptorPool dp;OK(vkCreateDescriptorPool(dev,&dc,nullptr,&dp));VkDescriptorSetAllocateInfo sa{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,nullptr,dp,1,&layout};VkDescriptorSet ds;OK(vkAllocateDescriptorSets(dev,&sa,&ds));VkDescriptorBufferInfo dbi{buffer,0,512};VkWriteDescriptorSet w{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};w.dstSet=ds;w.descriptorCount=1;w.descriptorType=VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;w.pBufferInfo=&dbi;vkUpdateDescriptorSets(dev,1,&w,0,nullptr);vkCmdBindPipeline(cb,VK_PIPELINE_BIND_POINT_COMPUTE,pipe);vkCmdBindDescriptorSets(cb,VK_PIPELINE_BIND_POINT_COMPUTE,pl,0,1,&ds,0,nullptr);vkCmdDispatch(cb,1,1,1);
 }
 GET(vkCmdPipelineBarrier);VkMemoryBarrier barrier{VK_STRUCTURE_TYPE_MEMORY_BARRIER,nullptr,VK_ACCESS_MEMORY_WRITE_BIT,VK_ACCESS_HOST_READ_BIT};vkCmdPipelineBarrier(cb,VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,VK_PIPELINE_STAGE_HOST_BIT,0,1,&barrier,0,nullptr,0,nullptr);OK(vkEndCommandBuffer(cb));VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};submit.commandBufferCount=1;submit.pCommandBuffers=&cb;auto start=std::chrono::steady_clock::now();OK(vkQueueSubmit(queue,1,&submit,nullptr));OK(vkQueueWaitIdle(queue));auto elapsed=std::chrono::duration<double,std::nano>(std::chrono::steady_clock::now()-start).count();
 if(TEST(timestamp)){GET(vkGetQueryPoolResults);uint64_t t[]={UINT64_MAX,UINT64_MAX};OK(vkGetQueryPoolResults(dev,queries,0,2,sizeof(t),t,8,VK_QUERY_RESULT_64_BIT|VK_QUERY_RESULT_WAIT_BIT));auto delta=(t[1]-t[0])&(UINT64_MAX>>(64-bits));printf("ticks=%llu,%llu delta=%llu ns=%.2f wall_ns=%.0f fill=%x\n",t[0],t[1],delta,delta*double(p.limits.timestampPeriod),elapsed,out[0]);for(int i=0;i<262144;i++)if(out[i]!=0x12345678)return 4;return !delta||p.limits.timestampPeriod<=0;}
 for(unsigned i=0;i<32;i++)if(TEST(half)){printf(" %u",out[i]);if(out[i]!=12*(i+1)+1)return 4;}else{auto v=out+4*i;printf(" %u:%u,%u,%u",v[0],v[1],v[2],v[3]);if(v[0]>=sg.subgroupSize||v[1]!=(sg.subgroupSize+2)/3||v[2]!=(v[0]^1)||v[3]!=sg.subgroupSize)return 4;}puts("");return 0;
}
