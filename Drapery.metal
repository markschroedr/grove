// A damped membrane about a pleated equilibrium. The rod pins row zero.
// Displacement is normal to the curtain, with geometric lift at the hem.
kernel void billow(constant uint4 &info [[buffer(0)]],device const float4 *rest [[buffer(1)]],
                   device const float2 *before [[buffer(2)]],device float2 *after [[buffer(3)]],
                   device const Contact *hits [[buffer(4)]],device const Body *bodies [[buffer(5)]],
                   uint i [[thread_position_in_grid]]) {
    uint n=info.x, x=i%n, y=(i/n)%n;
    if(y==0) {after[i]=0;return;}
    float4 p=rest[i];
    float2 s=before[i];
    float curve=before[x==0?i:i-1].x+before[x+1==n?i:i+1].x+
                before[i-n].x+before[y+1==n?i:i+n].x-4*s.x;
    float t=float(info.z)/120;
    float wind=0.07f*sin(2.4f*t+p.z*1.3f)+0.026f*sin(p.y+5*t-p.z*2);
    float v=s.y*0.982f+curve*0.16f+(wind*p.w-s.x)*0.0048f;
    float3 pos=p.xyz+float3(s.x,s.x*s.x*0.25f,0);
    for(uint k=0;k<info.y;k++) {
        float3 delta=bodies[k].position.xyz-pos;
        if(dot(delta,delta)>1.65f) continue;
        for(uint j=k*8;j<k*8+8;j++) {
            Contact c=hits[j];
            if(c.point.w!=-2) continue;
            float3 r=c.point.xyz-pos;
            float w=saturate(1-dot(r,r)*3.1f);
            v-=c.impulse.x*w*w*0.013f;
        }
    }
    v=clamp(v,-0.085f,0.085f);
    float bound=min(0.94f,4.0f*p.w);
    float d=clamp(s.x+v,-bound,bound);
    after[i]=float2(d,d-s.x);
}

kernel void weave(constant uint4 &info [[buffer(0)]],device const float4 *rest [[buffer(1)]],
                  device const float2 *motion [[buffer(3)]],device float4 *vertices [[buffer(6)]],
                  device const uint *offset [[buffer(7)]],uint i [[thread_position_in_grid]]) {
    uint n=info.x, cells=(n-1)*(n-1);
    uint k=(i/cells)*n*n+((i%cells)/(n-1))*n+i%(n-1);
    uint corner[6]={0,1,n+1,0,n+1,n};
    for(uint j=0;j<6;j++) {
        uint at=k+corner[j];
        float d=motion[at].x;
        vertices[offset[1]+6*i+j].xyz=rest[at].xyz+float3(d,d*d*0.25f,0);
    }
}
