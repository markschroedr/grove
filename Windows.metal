struct Anchor { float4 position, orientation; uint shape, changed; };
struct Region {float4 lo,hi;};
uint bucket(int3 cell,uint size) {
    uint3 t=as_type<uint3>(cell)*uint3(73856093,19349663,83492791);
    return (t.x^t.y^t.z)%size;
}
// The displacement bound covers every mesh point AND probe. Predict a
// half-step ahead when there is room. Check actual motion on every tick,
// so an unexpected impulse never consumes a stale coverage certificate.
kernel void binBodies(device const Body *b [[buffer(0)]],device const float4 *bounds [[buffer(1)]],
                      device Anchor *anchors [[buffer(2)]], device atomic_uint *heads [[buffer(3)]],
                      device uint *links [[buffer(4)]],constant uint4 &cfg [[buffer(10)]],
                      constant Params &p [[buffer(11)]],uint i [[thread_position_in_grid]]) {
    Body body=b[i]; Anchor a=anchors[i];
    uint shape=uint(body.position.w);
    float r=bounds[shape].w;
    float shift=distance(body.position.xyz,a.position.xyz)+2*r*distance(a.orientation,body.orientation);
    a.changed=uint(a.shape!=shape || shift>=a.position.w);
    if(a.changed) {
        float3 lead=body.velocity.xyz*(p.dt*0.5f);
        float dist=length(lead);
        float pad=r*0.005f;
        if(dist+pad>0.011f*r) lead=0;
        a.position=float4(body.position.xyz+lead,pad+length(lead));
        a.orientation=body.orientation;
        a.shape=shape;
    }
    uint cell=bucket(int3(floor(a.position.xyz/as_type<float>(cfg.z))),cfg.y);
    anchors[i]=a;
    links[i]=atomic_exchange_explicit(&heads[cell],i,memory_order_relaxed);
}

bool overlaps(float3 p,float r,float3 lo,float3 hi) {
    float3 t=clamp(p,lo,hi)-p;
    return dot(t,t)<=r*r;
}


struct Segment {float4 mid, halfStep;};
struct Target {float3x3 R; float3 centre; float4 extent;float pad;uint shape;};

bool possible(threadgroup const Target &t,float3 mid,float3 halfSize) {
    float3 c=t.R*mid+t.centre;
    float3 h=abs(t.R[0])*halfSize.x+abs(t.R[1])*halfSize.y+abs(t.R[2])*halfSize.z+t.pad;
    float3 gap=abs(c)-h;
    if(any(gap>t.extent.xyz)) return false;
    if(t.shape==0xffffffff) return true;
    gap=max(gap,0.0f);
    if(dot(gap,gap)>t.extent.w*t.extent.w) return false;
    return true;
}
// A line enters a small subset of its bounding box. Keep the ray if any
// quarter can reach its cell's triangle slab, with both motion budgets.
bool segmentPossible(threadgroup const Target &t,Segment s,device const float4 *field) {
    float3 c=t.R*s.mid.xyz+t.centre;
    float3 d=t.R*s.halfStep.xyz;
    float3 gap=abs(c)-abs(d)-t.pad;
    if(any(gap>t.extent.xyz)) return false;
    if(t.shape==0xffffffff) return true;
    float u=clamp(-dot(c,d)/max(1e-10f,dot(d,d)),-1.0f,1.0f);
    if(length_squared(c+d*u)>(t.extent.w+t.pad)*(t.extent.w+t.pad)) return false;
    float scale=16.0f/t.extent.w;
    // The full half-segment plus allowed motion must fit the one-cell halo.
    float3 h=abs(d)*0.25f+t.pad;
    if(any(h*scale>0.999f)) return true;
    bool keep=false;
    for(int k=0;k<4;k++) {
        float3 v=c+d*(float(k)*0.5f-0.75f);
        int3 at=clamp(int3(floor(v*scale+16.0f)),0,31);
        float4 plane=field[((32*t.shape+at.z)*32+at.y)*32+at.x];
        float offset=abs(dot(plane.xyz,v)+plane.w);
        float reach=abs(dot(plane.xyz,d))*0.25f+t.pad*length(plane.xyz);
        keep|=offset<=reach+1.001f;
    }
    return keep;
}
kernel void findWindows(device const float4 *bounds [[buffer(1)]],device const Anchor *anchors [[buffer(2)]],
                        device const uint *heads [[buffer(3)]],device const uint *links [[buffer(4)]],
                        device const Region *tree [[buffer(5)]],device const float4 *field [[buffer(6)]],
                        device atomic_uint *active [[buffer(7)]], device uint4 *totals [[buffer(8)]],
                        device const uint *counts [[buffer(9)]], constant uint4 &cfg [[buffer(10)]],
                        device const Region *packets [[buffer(12)]],
                        device const Segment *segments [[buffer(13)]],
                        device const uint *ranges [[buffer(14)]],
                        uint id [[threadgroup_position_in_grid]],uint lane [[thread_index_in_threadgroup]]) {
    threadgroup atomic_uint n,dirty;
    threadgroup uint candidates[128];

    Anchor a=anchors[id];
    float4 source=bounds[a.shape];
    float r=source.w+a.position.w+0.00015f;
    if(lane==0) {
        atomic_store_explicit(&n,0,memory_order_relaxed);
        atomic_store_explicit(&dirty,a.changed,memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(lane<27) {
        float scale=as_type<float>(cfg.z);
        int3 cell=int3(floor(a.position.xyz/scale))+int3(lane%3,(lane/3)%3,lane/9)-1;
        for(uint k=heads[bucket(cell,cfg.y)];k!=0xffffffff;k=links[k]) {
            if(k==id) continue;
            Anchor b=anchors[k];
            if(any(int3(floor(b.position.xyz/scale))!=cell)) continue;
            float radius=r+bounds[b.shape].w+b.position.w;
            float3 delta=b.position.xyz-a.position.xyz;
            if(dot(delta,delta)>radius*radius) continue;
            uint at=atomic_fetch_add_explicit(&n,1,memory_order_relaxed);
            if(at<128) candidates[at]=k;
            if(b.changed) atomic_store_explicit(&dirty,1,memory_order_relaxed);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint nearby=atomic_load_explicit(&n,memory_order_relaxed);
    // A new neighbour necessarily moved its anchor, or we moved ours.
    // Departures can only leave extra rays. Drop them on a count change.
    if(lane==0 && totals[id].y!=nearby) atomic_store_explicit(&dirty,1,memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(!atomic_load_explicit(&dirty,memory_order_relaxed)) {
        if(lane==0) totals[id].z=0;
        return;
    }
    if(lane==0) {
        for(uint k=0;k<cfg.w;) {
            Region node=tree[k];
            uint next=as_type<uint>(node.lo.w);
            if(!overlaps(a.position.xyz,r,node.lo.xyz,node.hi.xyz)) { k=next; continue; }
            if(next==k+1) {
                uint at=atomic_fetch_add_explicit(&n,1,memory_order_relaxed);
                if(at>=128) break;
                candidates[at]=k;
            }
            k++;
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint num=atomic_load_explicit(&n,memory_order_relaxed);

    if(num==0) { if(lane==0) totals[id]=uint4(0,0,1,0); return; }
    threadgroup Target targets[128];
    if(lane<num && num<=128) {
        uint k=candidates[lane];
        Target t;
        float3 delta;
        float4 inverse=float4(0,0,0,1);
        t.pad=a.position.w+0.00015f;
        if(lane<nearby) {
            Anchor b=anchors[k];
            t.shape=b.shape;t.pad+=b.position.w;
            t.extent=bounds[b.shape];
            delta=a.position.xyz-b.position.xyz;
            inverse=b.orientation*float4(-1,-1,-1,1);
        } else {
            Region node=tree[k];
            t.shape=0xffffffff;
            t.extent=float4((node.hi.xyz-node.lo.xyz)*0.5f,0);
            delta=a.position.xyz-(node.hi.xyz+node.lo.xyz)*0.5f;
        }
        t.centre=turn(inverse,delta);
        t.R=float3x3(turn(inverse,turn(a.orientation,float3(1,0,0))),
                     turn(inverse,turn(a.orientation,float3(0,1,0))),
                     turn(inverse,turn(a.orientation,float3(0,0,1))));
        targets[lane]=t;
    }
    uint end=counts[a.shape];
    device atomic_uint *out=active+cfg.x*id;
    for(uint k=lane;k<cfg.x && k/128*4096<end;k+=128) {
        uint size=uint(clamp((int(end)-int(k%128)+127)/128-int(k/128)*32,0,32));
        // Overflow means no evidence for rejecting anything. Keep every ray.
        uint bits=size==32 ? 0xffffffff:(1u<<size)-1;
        atomic_store_explicit(out+k,num>128?bits:0,memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);
    uint rays=0;
    if(num<=128) {
        // First one lane per neighbour. After voting, one lane per segment.
        // Set the ORIGINAL probe bit to preserve order and sector tie breaks.
        for(uint g=ranges[a.shape]+lane/32;g<ranges[a.shape+1];g+=4) {
            Region packet=packets[g];
            uint begin=as_type<uint>(packet.lo.w), count=as_type<uint>(packet.hi.w)-begin;
            float3 mid=(packet.hi.xyz+packet.lo.xyz)*0.5f;
            float3 radius=(packet.hi.xyz-packet.lo.xyz)*0.5f;
            uint l=lane%32;
            bool need=false;
            uint j=0;
            for(uint base=0;base<num;base+=32) {
                uint k=base+l;
                bool keep=k<num && possible(targets[k],mid,radius);
                uint mask=simd_sum(uint(keep)<<l);
                if(!mask) continue;
                Segment p=segments[begin+min(l,count-1)];
                j=as_type<uint>(p.mid.w);
                while(mask) {
                    uint other=base+ctz(mask); mask&=mask-1;
                    need|=segmentPossible(targets[other],p,field);
                }
            }
            if(need && l<count) {
                atomic_fetch_or_explicit(out+(j/4096)*128+j%128,1u<<((j/128)%32),memory_order_relaxed);
                rays++;
            }
        }
    }
    threadgroup uint sums[4];
    rays=simd_sum(rays);
    if(lane%32==0) sums[lane/32]=rays;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(lane==0) totals[id]=uint4(num>128?end:sums[0]+sums[1]+sums[2]+sums[3],nearby,1,num);
}
