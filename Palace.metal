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

void palaceSurface(device const float4 *v,float2 bary, uint triangle, float3 pos, bool banner, bool detailed,
                   float depth,thread float3 &base,thread float3 &n,thread float &metal,thread float &rough) {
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
        float3 silk=dye==1?float3(0.012,0.032,0.177):(dye==2?float3(0.33,0.009,0.017):float3(0.012,0.106,0.039));
        float gold=brocade(uv,banner,min(0.021f,0.001f+depth*0.0007f));
        float weave=sin(uv.y*2360)*sin(uv.x*1930)*(1-smoothstep(0.85f,2.1f,depth));
        float nap=0.85f+0.13f*noise(uv*float2(53,19))+0.09f*noise(uv*143)+0.076f*weave;
        base=mix(silk,float3(0.67,0.325,0.071),gold)*nap;
        metal=gold*0.47f;
        rough=0.83f-0.39f*gold;
        if(detailed) n=normalize(n+float3(0,0.022f*weave,0.036f*(noise(uv*83)-0.5f)));
        return;
    }
    if(base.r>2) {
        base.r-=2;
        base*=0.86f+0.24f*noise(pos.xz*73+pos.y*99);
        metal=0.78;rough=0.29;
        return;
    }
    if(base.g>base.r*1.35f) {base*=0.78;rough=0.38;return;}
    bool ground=abs(pos.y)<0.001f;
    float2 st=abs(n.y)>0.68f?pos.xz:float2(abs(n.z)>abs(n.x)?pos.x:pos.z,pos.y);
    float broad=noise(st*1.85f), grain=noise(st*25), chip=noise(st*117);
    float2 unitSize=ground?float2(0.72,1.24):float2(1.05,0.45);
    float2 q=st/unitSize;
    if(ground) q.y+=floor(q.x)*0.5f;
    else q.x+=floor(q.y)*0.5f;
    float2 edge=(0.5f-abs(fract(q)-0.5f))*unitSize;
    float seam=min(edge.x,edge.y)+(grain-0.5f)*0.007f+(chip-0.5f)*0.003f;
    float courses=ground || (abs(n.y)<0.06f && (abs(pos.z)>12.5 || abs(pos.x)>7.55 || pos.y>9.6))?1:0;
    float tile=0.86f+0.24f*hash2(floor(q));
    if(ground) base=float3(0.42,0.359,0.285);
    base*=mix(1.0f,tile*(0.24f+0.76f*smoothstep(0.0007f,0.0065f,seam)),courses);
    float patina=noise(st*6+grain*0.3f);
    float pits=smoothstep(0.68f,0.81f,chip*0.53f+grain*0.27f+patina*0.2f);
    base*=0.58f+0.34f*broad+0.18f*grain+0.18f*chip;
    base*=1-0.71f*pits;
    if(ground) base*=0.76f+0.26f*smoothstep(0.2f,0.62f,patina+broad*0.14f);
    rough=ground?0.36f+0.31f*grain:0.73f;
    if(detailed) {
        float3 sand=float3(chip,grain,noise(st*175))-0.5f;
        n=normalize(n+sand*(0.16f+pits*0.66f)+float3(0.08,-0.05,0.095)*courses*(1-smoothstep(0.002f,0.013f,seam)));
    }
}
