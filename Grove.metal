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
            float depth=min(0.38f,(b.distance-h.distance)*0.5f);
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

kernel void contacts(instance_acceleration_structure world [[buffer(0)]],
                     instance_acceleration_structure moving [[buffer(1)]],
                     device const Instance *fixed [[buffer(2)]],
                     device const Instance *mobile [[buffer(3)]],
                     device const float4 *vertices [[buffer(4)]],
                     device const uint *offset [[buffer(5)]],
                     device Body *bodies [[buffer(6)]],
                     device const Probe *probes [[buffer(7)]],
                     device Contact *manifold [[buffer(8)]],
                     constant Params &p [[buffer(9)]],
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
    for(uint i=lane;i<p.grid*p.grid*12;i+=width) {
        Probe pr=probes[i]; float len=pr.start.w;
        if(len<=0.0002f) continue;
        float3 o=body.position.xyz+turn(body.orientation,pr.start.xyz);
        float3 d=turn(body.orientation,pr.travel.xyz);
        ray r(o,d,0.00001f,len-0.0001f);
        auto h=test.intersect(r,world);
        int other=-1;
        if(p.count>1) {
            auto m=test.intersect(r,moving);
            if(m.type!=intersection_type::none && m.instance_id!=id &&
              (h.type==intersection_type::none || m.distance<h.distance)) {
                h=m; other=int(m.instance_id);
            }
        }
        if(h.type==intersection_type::none) continue;
        Instance ins=other<0 ? fixed[h.instance_id] : mobile[other];
        float3 n=normalize(ins.matrix()*normal(vertices+offset[ins.mesh]+3*h.primitive_id));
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
    if(rank && rank==atomic_load_explicit(&best[slot],memory_order_relaxed))
        manifold[id*8+slot]=found;
}

// Relaxed projected Jacobi. Each contact applies equal and opposite impulses.
// Integer accumulation keeps cross-workgroup sums independent of GPU ordering.
constant float invI=0.93; // scalar approximation for the unit-mass ring
float3 speed(Body b,float3 r) { return b.velocity.xyz+cross(b.spin.xyz,r); }
void accumulate(device Delta &sum,float3 r,float3 impulse) {
    int3 v=int3(round(impulse*100000)), w=int3(round(cross(r,impulse)*(invI*100000)));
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
    float mass=1+invI*dot(t,t);
    if(j>=0) {
        z=c.point.xyz-b[j].position.xyz;
        dv-=speed(b[j],z); t=cross(z,n); mass+=1+invI*dot(t,t);
    }
    float vn=dot(dv,n), bias=clamp((c.axis.w-0.0015f)*0.18f/p.dt,0.0f,2.0f);
    float gain=(j>=0 ? 0.10f : 0.16f) / mass;
    float3 old=c.impulse.xyz;
    float lambda=max(0.0f,dot(old,n)+(bias-vn)*gain);
    float3 slip=old-n*dot(old,n)-(dv-vn*n)*gain;
    float3 next=lambda*n+slip*min(1.0f,0.67f*lambda/max(1e-8f,length(slip)));
    hits[index].impulse.xyz=next;
    accumulate(change[i],a,next-old);
    if(j>=0) accumulate(change[j],z,old-next);
}
kernel void advance(device Body *bodies [[buffer(0)]], device Instance *mobile [[buffer(1)]],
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
        mobile[i].x=turn(q,float3(1,0,0)); mobile[i].y=turn(q,float3(0,1,0));
        mobile[i].z=turn(q,float3(0,0,1)); mobile[i].p=b.position.xyz;
    }
    bodies[i]=b;
}

// Pick the visible surface once. A damped spring at that local point
// lets the user impart linear and angular velocity without CPU readback.
kernel void grab(instance_acceleration_structure world [[buffer(0)]],
                 instance_acceleration_structure moving [[buffer(1)]],
                 device Body *b [[buffer(2)]], device float4 *pick [[buffer(3)]],
                 constant float4 *input [[buffer(4)]]) {
    if(input[0].w==0) { pick[0].w=0; return; }
    float3 eye=input[0].xyz, dir=input[1].xyz;
    if(pick[0].w==0) {
        Tracer t; t.assume_geometry_type(geometry_type::triangle);
        ray r(eye,dir,0.01f,150.0f);
        auto h=t.intersect(r,moving), obstacle=t.intersect(r,world);
        pick[0].w=-1;
        if(h.type==intersection_type::none ||
           (obstacle.type!=intersection_type::none && obstacle.distance<h.distance)) return;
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
    b[id].spin.xyz+=cross(arm,change)*invI;
}
struct Camera { float4 eye, forward, right, up; };
constant float3 sun=float3(-0.455f,0.731f,0.509f);
float hash2(float2 p) {
    float3 t=fract(float3(p.xyx)*0.1031f);
    t+=dot(t,t.yzx+33.33f);
    return fract((t.x+t.y)*t.z);
}
float noise(float2 p) {
    float2 a=floor(p),f=fract(p); f=f*f*(3-2*f);
    return mix(mix(hash2(a),hash2(a+float2(1,0)),f.x),
               mix(hash2(a+float2(0,1)),hash2(a+1),f.x),f.y);
}
kernel void draw(instance_acceleration_structure world [[buffer(0)]],
                 instance_acceleration_structure moving [[buffer(1)]],
                 device const Instance *fixed [[buffer(2)]],
                 device const Instance *mobile [[buffer(3)]],
                 device const float4 *vertices [[buffer(4)]],
                 device const uint *offset [[buffer(5)]],
                 constant Camera &cam [[buffer(6)]], texture2d<float,access::write> image [[texture(0)]],
                 uint2 xy [[thread_position_in_grid]]) {
    float2 size=float2(image.get_width(),image.get_height());
    float2 uv=(float2(xy)+0.5f-0.5f*size)*(2/size.y);
    float3 d=normalize(cam.forward.xyz+uv.x*cam.right.xyz-uv.y*cam.up.xyz);
    float3 eye=cam.eye.xyz;
    Tracer test; test.assume_geometry_type(geometry_type::triangle);
    ray view(eye,d,0.025f,1200.0f);
    auto h=test.intersect(view,world);
    auto m=test.intersect(view,moving);
    bool dynamic=m.type!=intersection_type::none && (h.type==intersection_type::none || m.distance<h.distance);
    if(dynamic) h=m;
    float3 mist=float3(0.83,0.89,0.83);
    float3 color=mix(mist,float3(0.15,0.43,0.76),saturate(d.y*2));
    if(h.type!=intersection_type::none) {
        Instance ins=dynamic ? mobile[h.instance_id] : fixed[h.instance_id];
        device const float4 *v=vertices+offset[ins.mesh]+3*h.primitive_id;
        float3 albedo=float3(v[0].w,v[1].w,v[2].w);
        float3 n=normalize(ins.matrix()*normal(v));
        if(dot(n,d)>0) n=-n;
        float3 pos=eye+h.distance*d;
        float ndl=dot(n,sun);
        bool leaf=albedo.g>albedo.r*1.35;
        float light=leaf ? abs(ndl)*0.85+0.15 : max(0.0f,ndl);
        if(light>0) {
            Tracer shadow; shadow.assume_geometry_type(geometry_type::triangle);
            shadow.accept_any_intersection(true);
            ray r(pos,sun,0.002f+h.distance*0.00003f,140.0f);
            if(shadow.intersect(r,world).type!=intersection_type::none ||
               shadow.intersect(r,moving).type!=intersection_type::none) light=0;
        }
        float ao=1;
        if(!leaf && h.distance<45) {
            // A short sky test anchors moving bodies to their surroundings.
            float3 dir=normalize(n+float3(0.22,0.65,-0.23));
            ray ambient(pos,dir,0.002f,1.8f);
            auto u=test.intersect(ambient,world),vHit=test.intersect(ambient,moving);
            float dist=min(u.type==intersection_type::none?1.8f:u.distance,
                           vHit.type==intersection_type::none?1.8f:vHit.distance);
            ao=0.36f+0.64f*smoothstep(0.0f,1.8f,dist);
        }
        if(!dynamic && ins.mesh==0) {
            float2 st=pos.xz+pos.y*float2(0.56,0.8);
            float wear=0.53f*noise(st*0.83f)+0.29f*noise(st*4.6f)+0.18f*noise(st*25);
            if(pos.y<0 && n.y>0.95f) {
                albedo=mix(float3(0.05,0.077,0.022),float3(0.37,0.24,0.12),smoothstep(0.25f,0.65f,wear));
            } else {
                albedo=mix(albedo,float3(0.085,0.112,0.034),smoothstep(0.57f,0.77f,wear));
            }
            albedo*=0.57f+0.78f*wear;
        }
        float3 sky=float3(0.26,0.35,0.46)*(0.71+0.29*n.y)*ao;
        float3 direct=light*float3(1.4,1.22,0.9);
        color=albedo*(sky+direct);
        float fog=1-exp(-max(0.0f,h.distance-8)*(0.0012f+0.0008f*exp(-max(0.0f,pos.y)*0.06f)));
        color=mix(color,mist,fog);
    }
    color=1.0f-exp(-color*1.5f);
    image.write(float4(pow(color,float3(1.0f/2.2f)),1),xy);
}
