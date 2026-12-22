#include <metal_stdlib>
using namespace metal;
struct VOut{ float4 position [[position]]; };
struct PrimOut{ float4 color [[attribute(0)]]; };
kernel void mesh_main(mesh<VOut,PrimOut,3,1,topology::triangle> m [[mesh_out]], uint lid [[threadgroup_position_in_threadgroup]])
{
    float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)};
    if(lid<3){ VOut v; v.position=float4(p[lid],0,1); m.set_vertex(lid,v); }
    if(lid==0){ PrimOut po; po.color=float4(1,0,0,1); m.set_primitive(0,po); m.set_primitive_count(1); m.set_indices(0, uchar3(0,1,2)); }
}
kernel void object_main(threadgroup uint32_t &prim [[primitive_count]], uint lid [[threadgroup_position_in_threadgroup]])
{
    if(lid==0) prim=1;
}
