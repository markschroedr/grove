// Displacements from a pleated hanging equilibrium, in metres. The rod
// pins row zero; the sides and hem move freely. A weaker diagonal weave
// lets the cloth shear. Creases carry less tension near the hem.
struct Node { float4 offset, velocity; };
kernel void billow(constant uint4 &info [[buffer(0)]],device const float4 *rest [[buffer(1)]],
                   device const Node *before [[buffer(2)]],device Node *after [[buffer(3)]],
                   device const Contact *hits [[buffer(4)]],device const uint *fabric [[buffer(5)]],
                   uint i [[thread_position_in_grid]]) {
    int n=int(info.x),x=int(i)%n,y=(int(i)/n)%n;
    if(!y) {after[i]=Node{};return;}
    float4 p=rest[i];
    float dt=as_type<float>(info.y),t=float(info.z)*dt;
    float3 d=before[i].offset.xyz, v=before[i].velocity.xyz;
    float3 pos=p.xyz+d;
    float3 force=0;
    for(int row=-1; row<=1; row++) for(int col=-1; col<=1; col++) {
        if((!row && !col) || x+col<0 || x+col>=n || y+row>=n) continue;
        int j=int(i)+row*n+col;
        float3 edge=rest[j].xyz-p.xyz;
        float3 delta=before[j].offset.xyz-d;
        float3 line=edge+delta;
        float strain=1-length(edge)*rsqrt(max(1e-8f,dot(line,line)));
        float stiffness=(row && col) ? 540.0f : (row ? 3180.0f : 1670.0f);
        force+=stiffness*max(strain,-0.23f)*line;
        if(!row || !col) {
            force+=delta*(570-310*p.w)+5*(before[j].velocity.xyz-v);
        }
    }
    float gust=sin(1.95f*t+1.6f*p.z+0.38f*p.y)+0.4f*sin(3.2f*t+2.7f*p.y-2.0f*p.z);
    float3 draft=float3(1.9f*gust,0.12f*gust,0.76f*sin(1.3f*t+1.8f*p.y+p.x));
    force+=draft*p.w-d*float3(8,21,11)-v*1.72f;
    v+=dt*force;
    for(uint k=0;k<fabric[0];k++) {
        Contact c=hits[fabric[1+k]];
        float3 r=c.point.xyz-pos;
        float w=saturate(1-dot(r,r)*4.6f);
        v-=c.impulse.xyz*float3(1.42,0.73,1.04)*w*w;
    }
    v*=min(1.0f,10.0f/max(1e-6f,length(v)));
    // Keep the entire swept panel inside the static search envelope.
    float3 limit=min(float3(1.15,0.43,0.37),float3(4.0f*p.w));
    float3 next=clamp(d+dt*v,-limit,limit);
    next.y=max(next.y,0.015f-p.y);
    after[i].offset=float4(next,0);
    after[i].velocity=float4((next-d)/dt,0);
}

kernel void weave(constant uint4 &info [[buffer(0)]],device const float4 *rest [[buffer(1)]],
                  device const Node *motion [[buffer(3)]],device float4 *vertices [[buffer(6)]],
                  device const uint *offset [[buffer(7)]],uint i [[thread_position_in_grid]]) {
    uint n=info.x, cells=(n-1)*(n-1);
    uint k=(i/cells)*n*n+((i%cells)/(n-1))*n+i%(n-1);
    uint corner[6]={0,1,n+1,0,n+1,n};
    for(uint j=0;j<6;j++) {
        uint at=k+corner[j];
        vertices[offset[1]+6*i+j].xyz=rest[at].xyz+motion[at].offset.xyz;
    }
}
