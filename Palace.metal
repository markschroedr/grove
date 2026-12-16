float noise(float2);
float hash2(float2);

// Coordinates belong to the fabric rather than world space. A rosette of
// repeated lobes, interlaced wire and two rows of running embroidery.
float2 warp(float v) {
    uint code=uint(-v);
    return float2((code>>10)&1023,code&1023)/1023.0f;
}
float threadLine(float d, float width, float footprint) {
    return 1-smoothstep(width,width+footprint,abs(d));
}
float brocade(float2 uv, bool banner, float footprint) {
    float2 p=(uv-float2(0.5,0.546))*float2(3.76,4.35);
    float r=length(p), t=atan2(p.y,p.x);
    float border=min(min(uv.y,1-uv.y),min(uv.x,1-uv.x));
    float line=threadLine(border-0.017f,0.005f,footprint*0.25f);
    if(banner && r<1.07f) {
        float scallop=r-0.929f-0.045f*cos(16*t);
        line+=threadLine(scallop,0.009f,footprint)+threadLine(scallop+0.042f,0.012f,footprint);
        line+=threadLine(r-0.75f,0.016f,footprint)+threadLine(r-0.19f,0.019f,footprint);
        line+=threadLine(r-0.818f-0.035f*cos(48*t),0.012f,footprint);
        float a=abs(fract(8*t/6.283185f+0.5f)-0.5f)*0.7854f;
        float2 petal=float2(r*cos(a)-0.448f,r*sin(a));
        float vein=length(petal*float2(3.85,7.3));
        float bud=length((petal-float2(0.058,0))*float2(5.5,12));
        line+=threadLine(vein-1,0.075f,footprint*6)+threadLine(bud-1,0.12f,footprint*7);
        line+=threadLine(petal.y,0.01f,footprint)*step(vein,1.0f);
        line+=threadLine(r-0.11f,0.017f,footprint);
        line+=0.49f*step(r,0.88f)*(0.55f+0.45f*cos(76*r+2.6f*sin(32*t)));
    }
    if(banner && r<0.92f) {
        float filigree=cos(54*t+4.4f*sin(r*47+cos(12*t)*1.6f));
        line+=0.54f*threadLine(filigree,0.27f,0.15f)*smoothstep(0.13f,0.25f,r);
        line+=threadLine(r-0.066f,0.011f,footprint);
    }
    float2 band=float2(fract(uv.x*14)-0.5f,(uv.y-0.916f)*16);
    line+=threadLine(length(band)-0.326f,0.041f,footprint*4);
    line+=threadLine(abs(band.y)-0.282f*cos(band.x*6.283185f),0.036f,footprint*4);
    line+=threadLine(abs(band.y)-0.46f,0.02f,footprint*4);
    line+=threadLine(length(abs(band)-float2(0.25,0.18)),0.074f,footprint*3);
    line+=threadLine(length(band)-0.18f,0.028f,footprint*3);
    return saturate(line);
}

// Periodic value noise. Each dimension wraps at an integer number of cells.
float field(float2 uv, float2 count) {
    float2 p=uv*count;
    float2 a=floor(p),b=a+1, f=fract(p);
    a-=count*floor(a/count);
    b-=count*floor(b/count);
    f=f*f*(3-2*f);
    return mix(mix(hash2(a),hash2(float2(b.x,a.y)),f.x),
               mix(hash2(float2(a.x,b.y)),hash2(b),f.x),f.y);
}

// A 2.4 m cross-cut through the limestone. Sediment, mineral seams and
// pockets vary together: the soft bands erode before the calcite does.
float3 quarry(float2 uv) {
    float2 bend=float2(field(uv,5),field(uv+0.38f,6))-0.5f;
    float2 p=uv+bend*0.058f;
    float grains=field(p,297), grit=field(p,751), sand=field(uv,1487);
    float fines=0.46f*grains+0.32f*grit+0.22f*sand;
    float silt=0.42f*field(p,14)+0.29f*field(p,33)+0.18f*field(p,83)+0.11f*fines;
    float2 cut=float2(p.x,p.y+p.x);
    cut.y+=0.076f*(silt-0.5f)+0.007f*(fines-0.5f);
    float layers=0.44f*field(cut,float2(6,23))+0.32f*field(cut,float2(16,87))+
                 0.24f*field(cut,float2(28,255));
    float vein=field(p,6)+0.30f*(silt-0.5f)+0.027f*(grit-0.5f);
    float line=1-smoothstep(0.002f,0.015f,abs(vein-0.47f));
    float rust=1-smoothstep(0.006f,0.05f,abs(vein-0.44f));
    float cavities=field(p,float2(155,226))*0.49f+grit*0.27f+silt*0.24f;
    float pit=smoothstep(0.688f,0.79f,cavities+0.30f*(layers-0.5f));
    pit=max(pit,smoothstep(0.78f,0.94f,sand*0.61f+grit*0.39f));
    float fleck=smoothstep(0.66f,0.79f,fines);
    float pale=0.41f+0.65f*(silt-0.5f)+0.49f*(layers-0.5f)+0.45f*(fines-0.5f);
    pale+=0.15f*line-0.093f*rust+0.14f*fleck;
    float height=silt*1.14f+layers*0.33f+0.24f*fines+0.087f*line-0.89f*pit;
    return float3(height,pale,pit);
}

float3 embroidery(float2 uv) {
    float2 p=(uv-float2(0.5,0.546))*float2(3.76,4.35);
    float r=length(p),angle=atan2(p.y,p.x);
    float gilt=brocade(uv,true,0.003f);
    // Fine couched spirals and narrow cords inside the large petals.
    float2 polar=float2(fract(angle*(16/6.283185f)+0.5f)-0.5f,r-0.824f);
    float2 bud=polar*float2(0.32,1);
    float ring=length(bud);
    float spiral=ring-0.0044f*atan2(bud.y,bud.x);
    float coil=threadLine(fract(spiral*36.17158f)-0.5f,0.098f,0.09f);
    gilt=max(gilt,coil*(1-smoothstep(0.091f,0.105f,ring)));
    float2 band=min(uv,1-uv)*float2(3.76,4.35);
    float hem=min(band.x,band.y);
    float along=band.x<band.y?uv.y*46:uv.x*40;
    float twist=sin(along*6.283185f)*0.021f;
    gilt=max(gilt,threadLine(abs(hem-0.12f)-abs(twist),0.003f,0.003f));
    // Tone-on-tone damask under the raised gold thread.
    float2 repeatUV=(uv-0.5f)*float2(12,14);
    float2 cell=abs(fract(repeatUV)-0.5f);
    float petal=length(float2(cell.x-cell.y,cell.x+cell.y-0.49f)*float2(5.5,2.4));
    float damask=1-smoothstep(0.055f,0.139f,abs(petal-0.79f));
    float stitching=sin(1420*r+12*cos(16*angle));
    float fuzz=noise(uv*1097);
    float nap=0.31f+0.17f*damask+0.21f*noise(uv*float2(313,36))+0.36f*(fuzz-0.5f);
    gilt*=0.75f+0.25f*smoothstep(0.15f,0.66f,fuzz);
    float ridge=0.74f*gilt+0.084f*stitching*gilt+0.10f*damask+0.086f*fuzz;
    return float3(ridge,gilt,nap+gilt*stitching*0.12f);
}

// Store two relief slopes and two pigment masks. Filter together in the mip chain.
kernel void carve(texture2d_array<half,access::write> atlas [[texture(0)]],
                  uint3 group [[threadgroup_position_in_grid]], uint3 lane [[thread_position_in_threadgroup]]) {
    int2 xy=int2(group.xy*14+lane.xy)-1;
    float2 uv=(float2(xy)+0.5f)/float(atlas.get_width());
    float3 material=group.z ? embroidery(uv) : quarry(uv);
    threadgroup float height[16][16];
    uint x=lane.x,y=lane.y;
    height[y][x]=material.x;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(x==0 || x==15 || y==0 || y==15 || any(xy>=int(atlas.get_width()))) return;
    float2 slope=float2(height[y][x-1]-height[y][x+1],height[y-1][x]-height[y+1][x]);
    atlas.write(half4(float4(0.5f+0.5f*slope,material.yz)),uint2(xy),group.z);
}

typedef texture2d_array<half> Finishes;
float4 relief(Finishes tiles, float2 uv, uint layer, float texels) {
    constexpr sampler filterMap(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
    float4 v=float4(tiles.sample(filterMap,uv,layer,level(log2(max(texels,1.0f)))));
    v.xy=2*v.xy-1;
    return v;
}

float3 decodeNormal(float code) {
    uint bits=uint(code);
    float2 xy=float2((bits>>10)&1023,bits&1023)/511.5f-1;
    float3 n=float3(xy,1-abs(xy.x)-abs(xy.y));
    n.xy-=sign(xy)*max(-n.z,0.0f);
    return normalize(n);
}

void alloy(float3 pos, float pixel, thread float3 &base, thread float3 &n,
           thread float &metal,thread float &rough) {
    float2 p=float2(pos.x+0.63f*pos.z,pos.y+0.17f*pos.z);
    float2 q=float2(pos.z-0.64f*pos.x,pos.y-0.31f*pos.z);
    float hammer=noise(p*57);
    float grain=noise(q*210);
    float mottling=noise(q*21)*0.34f+hammer*0.32f+grain*0.22f+noise(p*340)*0.12f;
    uint kind=uint(base.r)>>20;
    bool gilt=kind ? kind==3 : base.r>2.7f;
    bool iron=kind ? kind==1 : base.r<2.22f;
    float oxide=smoothstep(0.42f,0.77f,mottling)*(gilt?0.12f:(iron?0.78f:0.93f));
    float turned=noise(p*float2(32,695))*(1-smoothstep(0.00055f,0.0023f,pixel));
    float3 patina=iron ? float3(0.094,0.041,0.018) : float3(0.038,0.079,0.061);
    float3 bare=gilt ? float3(0.93,0.58,0.205) : (iron ? float3(0.258,0.172,0.097):float3(0.57,0.247,0.081));
    base=mix(bare*(0.66f+0.36f*grain+0.13f*turned),patina,oxide);
    rough=(gilt?0.21f:(iron?0.43f:0.29f))+0.29f*oxide+0.11f*hammer-0.054f*turned;
    metal=(iron?0.82f:0.94f)-0.83f*oxide;
    float3 dents=float3(hammer,grain,noise(q*103))-0.5f;
    n=normalize(n+dents*(0.068f+0.11f*oxide)*(1-smoothstep(0.002f,0.01f,pixel)));
}

// Coordinates are in the object's frame. Grain meanders around knots but
// stops at the joint. The end grain is cut across the fibres.
void timber(float2 st, float joint, float width, float3 across, float pixel, bool end,
            thread float3 &base,thread float3 &n,thread float &rough) {
    float board=floor(joint);
    float2 q=float2(fract(joint)-0.5f,st.y/width);
    float seed=hash2(float2(board,37));
    float2 knot=q-float2(seed*0.58f-0.29f,seed*6-3);
    float r=length(knot*float2(1.0,0.54));
    float bend=noise(st*float2(24,1.84)+seed)*0.11f;
    float x=q.x+bend+0.39f*knot.x*exp(-r*4)+0.009f*noise(st*float2(86,19));
    float rings=sin(68*x+4*sin(11*x+seed*3)+q.y*0.92f+7*seed);
    if(end) rings=sin(st.x*613+4*bend);
    float grain=noise(float2(x*63,st.y*12)+seed);
    float grooves=smoothstep(0.49f,0.96f,rings);
    float visible=1-smoothstep(0.0016f,0.008f,pixel);
    float age=0.63f+0.57f*seed+0.19f*noise(st*17);
    float pores=noise(float2(x*127,st.y*78));
    float tone=age*(0.87f+visible*(0.52f*grain-0.33f*grooves-0.14f+0.32f*(pores-0.5f)));
    float seam=(0.5f-abs(q.x))*width;
    float bevel=1-smoothstep(0.0002f,0.003f+pixel,seam);
    float eyes=exp(-r*r*56);
    base*=tone*mix(float3(1),float3(0.39,0.25,0.18),eyes)*(1-bevel*0.78f);
    rough=0.51f+0.20f*grain+0.14f*bevel;
    n=normalize(n+across*(0.38f*sign(q.x)*bevel+visible*0.11f*(grain-grooves)));
}

void palaceSurface(Finishes tiles, device const float4 *v,float2 bary, uint triangle, float3 pos, bool banner, bool detailed,
                   float pixel,thread float3 &base,thread float3 &n,thread float &metal,thread float &rough) {
    if(v[0].w<0) {
        float2 uv=warp(v[0].w)*(1-bary.x-bary.y)+warp(v[1].w)*bary.x+warp(v[2].w)*bary.y;
        uint dye=uint(-v[0].w)>>20;
        if(banner && detailed) {
            // Interpolate the normals of the four adjacent quads, in both
            // directions. Do not smooth across a free edge into another panel.
            int k=int(triangle/2), col=k%64, row=(k/64)%64;
            device const float4 *cell=v-3*(triangle%2);
            float2 f=(triangle&1)?float2(bary.x,bary.x+bary.y):float2(bary.x+bary.y,bary.y);
            int dx=f.x>0.5f ? 1 : -1, dy=f.y>0.5f ? 1 : -1;
            dx=clamp(col+dx,0,63)-col;
            dy=(clamp(row+dy,0,63)-row)*64;
            float2 w=abs(f-0.5f);
            float3 smoothN=0;
            for(int j=0;j<2;j++) for(int i=0;i<2;i++) {
                device const float4 *q=cell+6*(i*dx+j*dy);
                smoothN+=(normal(q)+normal(q+3))*(i?w.x:1-w.x)*(j?w.y:1-w.y);
            }
            n=normalize(smoothN);
        }
        float3 silk=dye==1?float3(0.009,0.023,0.108):(dye==2?float3(0.241,0.006,0.014):float3(0.009,0.085,0.022));
        float4 detail=relief(tiles,uv,1,pixel*(banner?494:1024));
        float gold=banner ? detail.z : brocade(uv,false,min(0.019f,0.001f+pixel*1.35f));
        float nap=0.36f+1.29f*detail.w+0.12f*noise(uv*float2(53,19));
        float2 yarn=uv*float2(1760,2224);
        float weave=sin(yarn.x*6.283185f)*cos(yarn.y*6.283185f)*(1-smoothstep(0.0007f,0.002f,pixel));
        base=mix(silk,float3(0.69,0.322,0.063),gold)*nap*(1+0.14f*weave);
        metal=gold*0.57f;
        rough=0.87f-gold*0.51f+0.05f*weave;
        if(detailed && banner) {
            float3 tangent=normalize(cross(float3(0,-1,0),n));
            if(tangent.z<0) tangent=-tangent;
            float3 weft=normalize(float3(0,-1,0)+n*n.y);
            n=normalize(n+(tangent*detail.x+weft*detail.y)*0.43f+weft*weave*0.054f);
        }
        return;
    }
    if(base.r>2) {
        alloy(pos,pixel,base,n,metal,rough);
        return;
    }
    if(base.b>2) {
        base.b-=2;
        timber(pos.zy,pos.z/0.156f,0.156f,float3(0,0,1),pixel,abs(n.y)>0.9f,base,n,rough);
        return;
    }
    if(base.g>base.r*1.35f) {base*=0.67;rough=0.39;return;}
    bool ground=abs(pos.y)<0.001f && abs(n.y)>0.99f;
    bool flat=abs(n.y)>0.68f;
    bool faceZ=abs(n.z)>abs(n.x);
    float3 u=flat || faceZ ? float3(1,0,0) : float3(0,0,1);
    float3 vAxis=flat ? float3(0,0,1) : float3(0,1,0);
    float2 st=float2(dot(pos,u),dot(pos,vAxis));
    bool courses=ground || (abs(n.y)<0.06f && (abs(pos.z)>12.5 || abs(pos.x)>7.55 || pos.y>9.6));
    float2 at=st;
    float2 bevel=0;
    float face=1;
    float open=0;
    if(courses) {
        float2 block=ground ? float2(0.688,1.31) : float2(1.06,0.453);
        float2 q=st/block;
        if(ground) q.y+=floor(q.x)*0.5f+0.32f*hash2(float2(floor(q.x),5.0f));
        else q.x+=floor(q.y)*0.5f+0.25f*hash2(float2(6.0f,floor(q.y)));
        float2 id=floor(q);
        float tint=hash2(id+9.13f);
        at+=2.4f*float2(tint,hash2(id+13.8f));
        float2 local=fract(q)-0.5f;
        float2 edge=(0.5f-abs(local))*block;
        float wear=noise(st*32)+0.46f*noise(st*118);
        float damage=0.021f*smoothstep(0.90f,1.36f,wear);
        float gap=min(edge.x,edge.y)-damage;
        float aa=min(0.016f,pixel*0.76f);
        float lip=1-smoothstep(0.002f,0.013f+aa,gap);
        open=1-smoothstep(0.0008f,0.0045f+aa,gap);
        bevel=sign(local)*(edge.x<edge.y ? float2(1,0) : float2(0,1))*lip*(1-open)*0.48f;
        face=(0.76f+0.39f*tint)*(1-0.77f*open)*(1-0.14f*lip);
        base*=mix(float3(0.94,0.89,0.83),float3(1,1.04,1.13),hash2(id+0.73f));
    }
    float4 rock=relief(tiles,at/2.4f,0,pixel*853);
    float pores=rock.w;
    float dull=noise(st*1.67f+rock.z*0.25f);
    if(ground) {
        // Worn traffic lane, darker dust in the unpolished margins.
        float polish=(1-smoothstep(0.94f,2.95f,abs(pos.x)+0.51f*dull))*(1-open);
        base*=float3(0.513,0.528,0.548);
        base*=0.73f+0.36f*dull+0.13f*polish;
        rough=0.67f-0.37f*polish+0.095f*dull;
    } else {
        float damp=(1-smoothstep(0.03f,0.54f,pos.y+0.19f*dull));
        base*=0.72f+0.28f*dull-0.38f*damp;
        rough=0.63f+0.14f*dull;
    }
    float ore=rock.z-0.42f;
    base*=face*(1-0.88f*pores)*max(0.21f,1+ore*float3(1.36,1.65,1.78));
    rough=clamp(rough+0.24f*pores-0.25f*ore+0.17f*open,0.24f,0.94f);
    if(detailed) {
        float2 slope=rock.xy*(ground?0.43f:0.53f)+bevel;
        float3 bump=slope.x*u+slope.y*vAxis;
        n=normalize(n+bump-n*dot(n,bump));
    }
}
