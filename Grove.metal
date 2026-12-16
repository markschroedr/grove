#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

struct Instance {
    packed_float3 x, y, z, p;
    uint options, mask, table, mesh;
    float3x3 matrix() const { return float3x3(float3(x),float3(y),float3(z)); }
};
struct Body {
    float4 position, orientation, velocity, spin;
    float4 stats; // static hits, dynamic hits, peak depth, peak spin
};
struct Probe { float4 start, travel; };
struct Contact { float4 point, axis, impulse; };
struct Delta { atomic_int v[3], w[3]; };
struct Params { uint count, grid; float dt, extent; };
float3 turn(float4 q, float3 v) {
    return v+2*cross(q.xyz,cross(q.xyz,v)+q.w*v);
}
float3 normal(device const float4 *v) {
    return normalize(cross(v[1].xyz-v[0].xyz,v[2].xyz-v[0].xyz));
}
typedef intersector<triangle_data,instancing> Tracer;

// Cast from six sides. Each ray finds its first solid interval, not a
// silhouette hull. When a chord crosses a hole, also probe the inner
// wall. The opposite cast covers the far interval. More than two
// intervals per line can leave interior surfaces unsampled.
// Rigid motion preserves these intervals, so trace the local mesh only once.
kernel void sampleShape(primitive_acceleration_structure shape [[buffer(0)]],
                        device Probe *probes [[buffer(1)]], constant Params &p [[buffer(2)]],
                        uint i [[thread_position_in_grid]]) {
    uint g=p.grid, side=i/(g*g), axis=side/2;
    float3 d=0; d[axis]=(side&1)?1.0:-1.0;
    float3 a=-d*p.extent;
    // Low discrepancy rather than rows: a grazing feature should not
    // disappear down the length of one empty grid line.
    uint j=i%(g*g);
    a[(axis+1)%3]=((float(j)+0.5f)*2/(g*g)-1)*p.extent;
    a[(axis+2)%3]=(fract(float(j)*0.61803398875f+0.5f)*2-1)*p.extent;
    intersector<triangle_data> test;
    test.assume_geometry_type(geometry_type::triangle);
    auto h=test.intersect(ray(a,d,0.0,2*p.extent),shape);
    Probe pr={}, inner={};
    if(h.type!=intersection_type::none) {
        auto b=test.intersect(ray(a,d,h.distance+0.0002,2*p.extent),shape);
        if(b.type!=intersection_type::none) {
            float depth=min(0.38f*BODY_SCALE,(b.distance-h.distance)*0.5f);
            pr.start=float4(a+d*(h.distance+depth),depth);
            pr.travel=float4(-d,0);
            auto next=test.intersect(ray(a,d,b.distance+0.0002,2*p.extent),shape);
            if(next.type!=intersection_type::none) {
                inner.start=float4(a+d*(b.distance-depth),depth);
                inner.travel=float4(d,0);
            }
        }
    }
    probes[2*i]=pr; probes[2*i+1]=inner;
}

// One SIMD group per shape packs hits in place, keeping neighbours
// together and all lanes busy when tracing the same mesh every tick.
kernel void compact(device Probe *probes [[buffer(0)]],
                    device uint *counts [[buffer(1)]], constant Params &p [[buffer(2)]],
                    uint lane [[thread_index_in_threadgroup]], uint width [[threads_per_threadgroup]],
                    uint shape [[threadgroup_position_in_grid]]) {
    uint size=p.grid*p.grid*12;
    device Probe *bank=probes+shape*size;
    uint end=0;
    for(uint i=0;i<size;i+=width) {
        Probe pr={};
        if(i+lane<size) pr=bank[i+lane];
        uint active=uint(pr.start.w>0.0002f);
        uint dst=end+simd_prefix_exclusive_sum(active);
        end+=simd_sum(active);
        simdgroup_barrier(mem_flags::mem_device);
        if(active) bank[dst]=pr;
    }
    if(!lane) counts[shape]=end;
}

float3 speed(Body b,float3 r) { return b.velocity.xyz+cross(b.spin.xyz,r); }

kernel void contacts(instance_acceleration_structure world [[buffer(0)]],
                     device const Instance *instances [[buffer(3)]],
                     device const float4 *vertices [[buffer(4)]],
                     device const uint *offset [[buffer(5)]],
                     device Body *bodies [[buffer(6)]],
                     device const Probe *probes [[buffer(7)]],
                     device Contact *manifold [[buffer(8)]],
                     constant Params &p [[buffer(9)]],
                     device const uint *counts [[buffer(10)]],
                     uint id [[threadgroup_position_in_grid]],
                     uint lane [[thread_index_in_threadgroup]],
                     uint width [[threads_per_threadgroup]]) {
    // One representative per spatial sector. Elect by projected depth,
    // resolving ties by lane so scheduling cannot change the chosen point.
    threadgroup atomic_uint best[8];
    if(lane<8) {
        atomic_store_explicit(&best[lane],0,memory_order_relaxed);
        manifold[id*8+lane]=Contact{};
    }
    threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);
    Body body=bodies[id];
    Tracer test; test.assume_geometry_type(geometry_type::triangle);
    Contact found={}; uint rank=0, slot=0;
    uint shape=uint(body.position.w), end=counts[shape];
    device const Probe *bank=probes+shape*p.grid*p.grid*12;
    for(uint i=lane;i<end;i+=width) {
        Probe pr=bank[i]; float len=pr.start.w;
        float3 o=body.position.xyz+turn(body.orientation,pr.start.xyz);
        float3 d=turn(body.orientation,pr.travel.xyz);
        ray r(o,d,0.00001f,len-0.0001f);
        auto h=test.intersect(r,world);
        if(h.type==intersection_type::none || h.instance_id==id) continue;
        int other=h.instance_id<p.count ? int(h.instance_id) : -1;
        Instance ins=instances[h.instance_id];
        float3 n=normalize(ins.matrix()*normal(vertices+offset[ins.mesh]+3*h.primitive_id));
        #if COURT
        if(ins.mesh==1) {
            other=-2;
            if(dot(n,d)>0) n=-n;
        }
        #endif
        float cosAngle=dot(n,d);
        // Outward ray crosses an entering face. Back faces are exits,
        // not extra constraints from the opposite side of a thin branch.
        if(cosAngle>=-0.05f) continue;
        float depth=(len-h.distance)*(-cosAngle);
        uint score=(uint(depth*1000000.0f)<<8) | (lane+1);
        if(score>rank) {
            float3 s=pr.start.xyz;
            slot=uint(s.x>0)+2*uint(s.y>0)+4*uint(s.z>0);
            found.point=float4(o+d*h.distance,float(other));
            found.axis=float4(n,depth);
            rank=score;
        }
    }
    if(rank) atomic_fetch_max_explicit(&best[slot],rank,memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(rank && rank==atomic_load_explicit(&best[slot],memory_order_relaxed)) {
        // Snapshot impact velocity once. Iterations target the same rebound;
        // support contacts below 1 m/s should settle rather than keep bouncing.
        int j=int(found.point.w);
        float3 relative=speed(body,found.point.xyz-body.position.xyz);
        if(j>=0) relative-=speed(bodies[j],found.point.xyz-bodies[j].position.xyz);
        float closing=-dot(relative,found.axis.xyz);
        float restitution=(j>=0 && shape==1 && bodies[j].position.w==1) ? 0.68f : 0.24f;
        found.impulse.w=closing>1 ? restitution*closing : 0;
        manifold[id*8+slot]=found;
    }
}

// Relaxed projected Jacobi. Each contact applies equal and opposite impulses.
// Integer accumulation keeps cross-workgroup sums independent of GPU ordering.
float invI(Body b) { return (b.position.w==1 ? 2.5f : (b.position.w==2 ? 1.5f:(b.position.w==3 ? 0.23f:0.93f)))/(BODY_SCALE*BODY_SCALE); } // unit mass, scalar ring inertia
void accumulate(device Delta &sum,float3 r,float3 impulse,float inertia) {
    int3 v=int3(round(impulse*100000)), w=int3(round(cross(r,impulse)*(inertia*100000)));
    for(uint k=0;k<3;k++) {
        atomic_fetch_add_explicit(&sum.v[k],v[k],memory_order_relaxed);
        atomic_fetch_add_explicit(&sum.w[k],w[k],memory_order_relaxed);
    }
}
kernel void solve(device const Body *b [[buffer(0)]],device Contact *hits [[buffer(1)]],
                  device Delta *change [[buffer(2)]], constant Params &p [[buffer(3)]],
                  uint index [[thread_position_in_grid]]) {
    Contact c=hits[index]; if(c.axis.w<=0) return;
    uint i=index/8; int j=int(c.point.w);
    float3 n=c.axis.xyz, a=c.point.xyz-b[i].position.xyz;
    float3 dv=speed(b[i],a), t=cross(a,n), z=0;
    float mass=1+invI(b[i])*dot(t,t);
    if(j>=0) {
        z=c.point.xyz-b[j].position.xyz;
        dv-=speed(b[j],z); t=cross(z,n); mass+=1+invI(b[j])*dot(t,t);
    }
    float vn=dot(dv,n), bias=clamp((c.axis.w-0.0015f)*0.18f/p.dt,0.0f,2.0f);
    float gain=(j>=0 ? 0.10f : 0.16f) / mass;
    float3 old=c.impulse.xyz;
    float lambda=max(0.0f,dot(old,n)+(max(bias,c.impulse.w)-vn)*gain);
    float3 slip=old-n*dot(old,n)-(dv-vn*n)*gain;
    float3 next=lambda*n+slip*min(1.0f,0.67f*lambda/max(1e-8f,length(slip)));
    hits[index].impulse.xyz=next;
    accumulate(change[i],a,next-old,invI(b[i]));
    if(j>=0) accumulate(change[j],z,old-next,invI(b[j]));
}
kernel void advance(device Body *bodies [[buffer(0)]], device Instance *instances [[buffer(1)]],
                    device Delta *change [[buffer(2)]], device const Contact *hits [[buffer(3)]],
                    constant Params &p [[buffer(4)]], constant uint &last [[buffer(5)]],
                    uint i [[thread_position_in_grid]]) {
    Body b=bodies[i];
    for(uint k=0;k<3;k++) {
        b.velocity[k]+=float(atomic_exchange_explicit(&change[i].v[k],0,memory_order_relaxed))*0.00001f;
        b.spin[k]+=float(atomic_exchange_explicit(&change[i].w[k],0,memory_order_relaxed))*0.00001f;
    }
    if(last) {
        for(uint k=0;k<8;k++) {
            Contact c=hits[i*8+k];
            if(c.axis.w>0) {
                b.stats[c.point.w<0 ? 0 : 1]+=1;
                b.stats.z=max(b.stats.z,c.axis.w);
            }
        }
        b.stats.w=max(b.stats.w,length(b.spin.xyz));
        b.position.xyz+=b.velocity.xyz*p.dt;
        b.velocity.y-=9.81f*p.dt;
        float4 q=b.orientation; float3 w=b.spin.xyz;
        q=normalize(q+0.5f*p.dt*float4(cross(w,q.xyz)+w*q.w,-dot(w,q.xyz)));
        b.orientation=q;
        instances[i].x=turn(q,float3(1,0,0)); instances[i].y=turn(q,float3(0,1,0));
        instances[i].z=turn(q,float3(0,0,1)); instances[i].p=b.position.xyz;
    }
    bodies[i]=b;
}

// Pick the visible surface once. A damped spring at that local point
// lets the user impart linear and angular velocity without CPU readback.
kernel void grab(instance_acceleration_structure world [[buffer(0)]],
                 constant Params &p [[buffer(1)]],
                 device Body *b [[buffer(2)]], device float4 *pick [[buffer(3)]],
                 constant float4 *input [[buffer(4)]]) {
    if(input[0].w==0) { pick[0].w=0; return; }
    float3 eye=input[0].xyz, dir=input[1].xyz;
    if(pick[0].w==0) {
        Tracer t; t.assume_geometry_type(geometry_type::triangle);
        ray r(eye,dir,0.01f,150.0f);
        auto h=t.intersect(r,world);
        pick[0].w=-1;
        if(h.type==intersection_type::none || h.instance_id>=p.count) return;
        Body body=b[h.instance_id];
        float3 delta=eye+dir*h.distance-body.position.xyz;
        float4 inverse=body.orientation*float4(-1,-1,-1,1);
        pick[0]=float4(turn(inverse,delta),h.distance);
        pick[1].x=float(h.instance_id);
    }
    if(pick[0].w<0) return;
    uint id=uint(pick[1].x); Body body=b[id];
    float3 arm=turn(body.orientation,pick[0].xyz);
    float3 error=eye+dir*pick[0].w-(body.position.xyz+arm);
    float3 target=error*min(11.0f,13.0f/max(1e-5f,length(error)));
    float3 change=(target-speed(body,arm))*min(0.3f,input[1].w*22.0f);
    b[id].velocity.xyz+=change;
    b[id].spin.xyz+=cross(arm,change)*invI(body);
}
