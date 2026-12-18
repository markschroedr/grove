// Scene-linear lighting. Visibility and all bounces see the physics meshes.
struct Camera { float4 eye, forward, right, up; };
struct Frame {
    Camera camera, previous;
    float2 jitter, priorJitter;
    uint number, sphereMesh, spotlight;
    float time;
};
#if COURT
constant float3 sun=float3(-0.136156,0.844161,-0.518754);
constant float3 daylight=float3(3.75,3.17,2.38);
#else
constant float3 sun=float3(-0.6110933,0.7363173,0.2905198);
constant float3 daylight=float3(3.35,2.52,1.56);
#endif
constant float3 zenith=float3(0.24,0.49,0.9);
float square(float x) { return x*x; }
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
// Value noise tends to its mean once a pixel covers several lattice cells.
float filteredNoise(float2 p, float frequency, float width) {
    float gain=1-smoothstep(0.35f,1.4f,frequency*width);
    return gain>0 ? mix(0.5f,noise(p*frequency),gain) : 0.5f;
}
float2 sequence(uint2 pixel, uint frame) {
    float h=fract(52.982f*fract(dot(float2(pixel),float2(0.06711056f,0.00583715f))));
    return fract(float2(h,hash2(float2(pixel)))+float2(0.75487766f,0.5698403f)*float(frame%1024));
}
float3 sky(float3 d) {
    float horizon=exp(-4*max(0.0f,d.y));
    float glow=saturate(dot(d,sun));
    return mix(zenith,float3(1.13,1.15,1.1),horizon)
        + daylight*(0.24f*powr(glow,12.0f)+0.6f*powr(glow,520.0f));
}
float3 haze(float3 c, float dist, float3 d, float altitude) {
    float optical=max(0.0f,dist-4)*(0.0011f+0.002f*exp(-max(0.0f,altitude)*0.048f));
    float3 mist=float3(0.32,0.435,0.51)+daylight*(0.018f+0.36f*powr(saturate(dot(d,sun)),6.0f));
    return mix(c,mist,1-exp(-optical));
}
float3 direction(float2 xy, float2 size, constant Frame &f) {
    float2 uv=(xy+0.5f+f.jitter-size*0.5f)*(2/size.y);
    return normalize(f.camera.forward.xyz+uv.x*f.camera.right.xyz-uv.y*f.camera.up.xyz);
}
struct Surface {
    float3 pos, n, base;
    float distance, metal, rough, leaf;
    bool glass;
    bool luminous, cloth;
    uint object;  // 0 for scenery, otherwise 1-based rigid body index
};
struct Scene {
    instance_acceleration_structure world;
    device const Instance *instances;
    device const float4 *vertices;
    device const uint *offset;
    uint sphereMesh;
    float cone;
    #if COURT
    Finishes finishes;
    #endif

    float3 sunlightThrough(float3 pos,float3 l,float bias) const {
        Tracer t; t.assume_geometry_type(geometry_type::triangle);
        t.accept_any_intersection(true);
        ray r(pos,l,bias,155.0f);
        auto h=t.intersect(r,world);
        if(h.type==intersection_type::none) return 1;
        if(instances[h.instance_id].mask!=2 || t.intersect(r,world,1u).type!=intersection_type::none) return 0;
        // Straight-through tint, not focused caustics.
        return float3(0.42,0.64,0.60);
    }
    Surface trace(ray r, bool detailed) const {
        Tracer t; t.assume_geometry_type(geometry_type::triangle);
        auto h=t.intersect(r,world);
        Surface s={};
        if(h.type==intersection_type::none) return s;
        Instance ins=instances[h.instance_id];
        bool rigid=ins.mesh>=sphereMesh-1;
        s.object=rigid ? h.instance_id+1 : 0;
        device const float4 *v=vertices+offset[ins.mesh]+3*h.primitive_id;
        s.distance=h.distance;
        s.pos=r.origin+h.distance*r.direction;
        s.base=float3(v[0].w,v[1].w,v[2].w);
        float3 meshN=normal(v);
        #if COURT
        if(v[0].w>=1048576) {
            float2 b=h.triangle_barycentric_coord;
            meshN=normalize(decodeNormal(v[0].w)*(1-b.x-b.y)+decodeNormal(v[1].w)*b.x+decodeNormal(v[2].w)*b.y);
        }
        #endif
        s.n=normalize(ins.matrix()*meshN);
        s.rough=0.82;
        float pixel=detailed ? cone*h.distance*rsqrt(max(0.08f,abs(dot(s.n,r.direction)))) : 0.008f;
        if(rigid) {
            float3 p=s.pos-float3(ins.p);
            if(ins.mesh==sphereMesh || ins.mask==4) {
                s.n=normalize(p);
                uint kind=h.instance_id%3;
                s.base=kind==1 ? float3(0.97,0.57,0.17) : (kind==2 ? float3(0.89,0.92,0.95) : float3(0.73,0.28,0.14));
                s.metal=1; s.rough=0.065;
                s.luminous=ins.mask==4;
                if(s.luminous) {
                    // Variation belongs to the rotating surface, not the camera.
                    float3 local=transpose(ins.matrix())*p/GLOBE_RADIUS;
                    float3 w=local*local;
                    float fleck=dot(w,float3(noise(local.yz*6),noise(local.xz*6),noise(local.xy*6)));
                    fleck+=0.24f*noise((local.xy+local.z*0.52f)*24);
                    float mu=saturate(-dot(s.n,r.direction));
                    float hot=saturate(0.11f+0.64f*mu+0.32f*(fleck-0.5f));
                    s.base=mix(float3(1.95,0.266,0.012),float3(13.6,4.55,0.59),hot*hot);
                }
            #if COURT
            } else if(ins.mesh==sphereMesh+1) {
                s.metal=1; s.rough=0.07;
            } else if(ins.mesh==sphereMesh+2) {
                float3 local=transpose(ins.matrix())*p;
                float3 axis=meshN;
                if(s.base.r>2) {
                    alloy(local,pixel,s.base,axis,s.metal,s.rough);
                } else {
                    float angle=atan2(local.z,local.x);
                    float plank=angle*5.729578f;
                    float3 across=float3(-sin(angle),0,cos(angle));
                    bool end=abs(axis.y)>0.88f;
                    float2 st=end ? local.xz : float2(plank*0.058f,local.y);
                    timber(st,end ? local.x/0.058f : plank,0.058f,across,pixel,end,s.base,axis,s.rough);
                }
                s.n=normalize(ins.matrix()*axis);
            #endif
            } else {
                float3 local=transpose(ins.matrix())*p/BODY_SCALE;
                float2 radial=normalize(local.xz);
                float2 uv=float2(length(local.xz)-1.12f,local.y)/float2(0.34f,0.29f);
                float2 grad=sign(uv)*powr(abs(uv),float2(2.63636f))/float2(0.34f,0.29f);
                s.n=normalize(ins.matrix()*float3(radial.x*grad.x,grad.y,radial.y*grad.x));
                #if COURT
                uint tone=h.instance_id%4;
                // Coloured vitreous glaze over a mottled mineral body.
                float2 st=local.xz+local.y*float2(0.41f,-0.73f);
                float fleck=noise(st*32+noise(st*8));
                float marble=noise(st*4.2f+fleck*0.36f);
                s.base=tone==0 ? float3(0.43,0.008,0.013):tone==1 ? float3(0.01,0.056,0.41):
                    tone==2 ? float3(0.009,0.236,0.065) : float3(0.62,0.271,0.014);
                s.base*=0.56f+0.69f*marble+0.21f*fleck;
                s.base+=float3(0.036,0.029,0.018)*smoothstep(0.71f,0.84f,marble);
                s.rough=0.145f+0.092f*fleck;
                #else
                bool gold=s.base.y>0.3f;
                s.metal=gold?0.98f:0.1f; s.rough=gold?0.22f:0.46f;
                if(gold) s.base=float3(0.96,0.56,0.18);
                else {
                    float patina=noise(local.xz*4.5f+local.y*3);
                    s.base=mix(float3(0.016,0.044,0.047),float3(0.052,0.175,0.127),patina);
                    if(detailed) s.base*=0.74f+0.48f*noise(local.xz*46+local.y*38);
                }
                #endif
            }
            if(ins.mask==2) {
                s.glass=true;
                s.base=0; s.metal=0; s.rough=0.065;
            }
        #if COURT
        } else {
            s.cloth=v[0].w<0;
            if(dot(s.n,r.direction)>0) s.n=-s.n;
            palaceSurface(finishes,v,h.triangle_barycentric_coord,h.primitive_id,s.pos,ins.mesh==1,detailed,
                          pixel,s.base,s.n,s.metal,s.rough);
        #else
        } else if(s.base.g>s.base.r*1.35f) {
            s.leaf=1;
            s.base*=float3(0.76,0.67,0.38);
            s.rough=0.46;
        } else if(ins.mesh==0) {
            float2 st=s.pos.xz+s.pos.y*float2(0.56,0.8);
            float coarse=noise(st*0.84f);
            float grain=filteredNoise(st,5.6f,pixel);
            float wear=0.55f*coarse+0.28f*grain+0.17f*filteredNoise(st,26.0f,pixel);
            bool ground=s.pos.y<0 && s.n.y>0.95f;
            if(ground) {
                s.base=mix(float3(0.03,0.05,0.013),float3(0.34,0.233,0.143),smoothstep(0.26f,0.63f,wear));
                s.rough=0.58;
            } else {
                s.base=mix(s.base*0.74f,float3(0.047,0.069,0.014),smoothstep(0.49f,0.76f,wear+0.08f*s.n.y));
            }
            if(abs(s.n.y)<0.1f && s.pos.z < -5 && s.pos.y>0) {
                float row=floor(s.pos.y/0.56f);
                float col=(abs(s.n.z)>0.5f ? s.pos.x:s.pos.z)/1.35f+0.5f*row;
                float2 edge=abs(fract(float2(col,s.pos.y/0.56f)+0.011f*grain)-0.5f);
                s.base*=0.76f+0.35f*hash2(float2(floor(col),row));
                s.base*=1-0.65f*smoothstep(0.472f,0.497f,max(edge.x,edge.y));
            }
            if(detailed) {
                float grit=filteredNoise(st,110.0f,pixel);
                s.base*=0.36f+0.66f*wear+0.48f*grit;
                s.n=normalize(s.n+float3(grit-0.5f,grain-0.5f,filteredNoise(st,75.0f,pixel)-0.5f)*0.19f);
            }
        } else {
            float3 p=s.pos-float3(ins.p);
            float2 bark=float2(p.x+p.z*0.81f,p.y*0.135f);
            s.base*=0.46f+0.38f*filteredNoise(bark,19.0f,pixel)+0.21f*filteredNoise(bark,67.0f,pixel);
        #endif
        }
        if(dot(s.n,r.direction)>0) s.n=-s.n;
        return s;
    }
};
float3 fresnel(Surface s,float v) {
    float3 f=mix(float3(0.04),s.base,s.metal);
    float t=1-saturate(v);
    return f+(1-f)*square(square(t))*t;
}
float3 sunlight(thread const Scene &scene,Surface s,float3 view,float3 l) {
    if(s.luminous) return s.base;
    float nl=dot(s.n,l);
    float transmitted=s.leaf*max(0.0f,-nl);
    #if COURT
    if(s.cloth) {
        // Thin dyed fabric transmits the sun; relief in the metallic yarn blocks it.
        transmitted=max(-nl,0.0f)*0.34f*(1-s.metal);
    }
    #endif
    if(nl<=0 && transmitted<=0) return 0;
    float3 light=scene.sunlightThrough(s.pos,l,0.001f+s.distance*0.00002f);
    if(light.g==0) return 0;
    float3 diffuse=s.base*(1-s.metal)*(max(nl,0.0f)+transmitted*float3(0.97,0.82,0.45));
    float3 h=normalize(l+view);
    // GGX, correlated Smith masking. daylight includes the Lambert 1/pi.
    float nv=max(0.001f,dot(s.n,view)), nh=saturate(dot(s.n,h));
    nl=saturate(nl);
    float a2=square(square(max(0.11f,s.rough)));
    float D=a2/square(nh*nh*(a2-1)+1);
    float V=0.5f/max(0.001f,nl*sqrt(nv*nv*(1-a2)+a2)+nv*sqrt(nl*nl*(1-a2)+a2));
    #if COURT
    if(s.cloth) {
        float grazing=powr(1-saturate(dot(view,h)),4.0f);
        diffuse+=sqrt(s.base)*(0.046f+grazing)*nl*(1-s.metal);
    }
    #endif
    return daylight*light*(diffuse+fresnel(s,dot(view,h))*min(38.0f,D*V*nl));
}
float3 environment(Surface s) {
    float up=saturate(0.5f+0.5f*s.n.y);
    #if COURT
    return s.base*mix(float3(0.035,0.022,0.018),float3(0.079,0.104,0.166),up)*(1-0.7f*s.metal);
    #else
    return s.base*mix(float3(0.13,0.107,0.066),float3(0.23,0.33,0.49),up)*(1-0.7f*s.metal);
    #endif
}
// Refraction uses the actual back face, not an alpha blend or a screen-space
// offset. The normal returned by trace always opposes the incident ray.
bool throughGlass(thread const Scene &scene, Surface entry, thread float3 &d,
                  thread float3 &start, thread float3 &energy) {
    constexpr float ior=1.5f;
    energy*=1-fresnel(entry,-dot(entry.n,d));
    d=refract(d,entry.n,1.0f/ior);
    for(int k=0;k<2;k++) {
        Surface exit=scene.trace(ray(start,d,0.001f,3.0f),false);
        if(exit.object!=entry.object) return false;
        energy*=exp(-float3(0.28,0.068,0.09)*exit.distance);
        float3 next=refract(d,exit.n,ior);
        start=exit.pos;
        if(length_squared(next)>0) {
            energy*=1-fresnel(exit,-dot(exit.n,d));
            d=next;
            return true;
        }
        // One internal reflection for glancing exits.
        d=reflect(d,exit.n);
    }
    return false;
}

// Trace both paths for primary glass. Later bounces follow transmission
// through glass and reflection from metals, including across materials.
float3 specularPath(thread const Scene &scene, Surface s, float3 d, float2 xi, bool transmit) {
    float3 energy=1, radiance=0;
    for(int i=0;i<2;i++) {
        float3 start=s.pos;
        if(transmit) {
            if(!throughGlass(scene,s,d,start,energy)) break;
        } else {
            energy*=fresnel(s,-dot(s.n,d));
            float blur=0.36f*square(s.rough);
            #if COURT
            if(s.metal>0 && s.rough>0.15f) {
                // Approximate the wide part of the reflection lobe with diffuse
                // courtyard light. Reserve a sharp ray for the polished fraction.
                float broad=smoothstep(0.17f,0.64f,s.rough)*0.90f;
                radiance+=energy*mix(float3(0.124,0.086,0.063),float3(0.22,0.26,0.32),
                                     saturate(s.n.y*0.5f+0.5f))*broad;
                energy*=1-broad;
                blur=0.77f*square(s.rough);
            }
            #endif
            float3 spread=float3(xi-0.5f,fract(xi.x*5)-0.5f);
            d=normalize(reflect(d,s.n)+blur*spread);
        }
        s=scene.trace(ray(start,d,0.002f,500.0f),false);
        if(!s.distance) return radiance+energy*sky(d);
        float3 incoming=sunlight(scene,s,-d,sun);
        if(s.luminous) return radiance+energy*incoming;
        bool follow=(s.metal>0.8f || s.glass) && i==0;
        if(!follow) incoming+=s.glass ? 0.36f*sky(d):environment(s);
        radiance+=energy*haze(incoming,s.distance,d,s.pos.y);
        if(!follow) break;
        transmit=s.glass;
    }
    return radiance;
}
kernel void draw(instance_acceleration_structure world [[buffer(0)]],
                 device const Instance *instances [[buffer(3)]],
                 device const float4 *vertices [[buffer(4)]],
                 device const uint *offset [[buffer(5)]],
                 constant Frame &f [[buffer(6)]],
                 texture2d<half,access::write> direct [[texture(0)]],
                 texture2d<half,access::write> surface [[texture(1)]],
                 texture2d<half,access::write> pigment [[texture(2)]],
                   #if COURT
                   Finishes finishes [[texture(10)]],
                   #endif
                 uint2 xy [[thread_position_in_grid]]) {
    float2 size=float2(direct.get_width(),direct.get_height());
    Scene scene={world,instances,vertices,offset,f.sphereMesh,2.0f/(size.y*length(f.camera.forward.xyz))
        #if COURT
        , finishes
        #endif
    };
    float3 d=direction(float2(xy),size,f);
    Surface s=scene.trace(ray(f.camera.eye.xyz,d,0.025f,1200.0f),true);
    float3 c=sky(d);
    if(s.distance>0) {
        float2 xi=sequence(xy,f.number);
        float3 l=normalize(sun+float3(xi-0.5f,0)*0.010f);
        c=sunlight(scene,s,-d,l);
        #if COURT
        if(!s.luminous) {
            // Projected solid angle of a sphere, with a rotating sample on its
            // apparent disc for penumbrae. Stop just short of the near surface
            // so neighbouring globes can occlude the light but it cannot occlude itself.
            float3 localLight=0;
            for(int j=0;j<LIGHT_COUNT;j++) {
                float3 toward=float3(instances[j].p)-s.pos;
                float r2=dot(toward,toward);
                if(r2>32 || dot(s.n,toward)<-GLOBE_RADIUS) continue;
                float dist=sqrt(r2);
                float3 axis=toward/dist;
                float3 side=normalize(cross(axis,abs(axis.y)<0.9f?float3(0,1,0):float3(0,0,1)));
                float a=6.283185f*xi.x+j*2.39996f;
                float3 disk=(side*cos(a)+cross(axis,side)*sin(a))*sqrt(fract(xi.y+j*0.618034f));
                float3 l=normalize(toward+disk*GLOBE_RADIUS);
                float nl=saturate(dot(s.n,l));
                if(!nl) continue;
                Tracer shadow; shadow.assume_geometry_type(geometry_type::triangle);
                shadow.accept_any_intersection(true);
                float along=dot(l,toward);
                float stop=along-sqrt(max(0.0f,square(GLOBE_RADIUS)-length_squared(toward-along*l)));
                if(stop>0.004f && shadow.intersect(ray(s.pos,l,0.0015f,stop-0.0015f),world,5u).type!=intersection_type::none) continue;
                float coverage=saturate(square(GLOBE_RADIUS)/r2)*(1-smoothstep(18.0f,32.0f,r2));
                float3 energy=coverage*nl*float3(7.85,2.18,0.235);
                localLight+=energy*s.base*(1-s.metal);
                if(s.rough>0.15f) {
                    float spec=saturate(dot(s.n,normalize(l-d)));
                    float power=clamp(2/max(0.003f,square(square(s.rough))+coverage)-2,2.0f,180.0f);
                    localLight+=energy*fresnel(s,-dot(s.n,d))*powr(spec,power)*(power+2)*0.125f;
                }
            }
            c+=localLight;
            if(s.cloth) {
                float rim=1-saturate(-dot(s.n,d));
                c+=sqrt(s.base)*square(rim)*(0.043f+0.07f*saturate(s.n.y));
            }
            float skyFill=saturate(1.0f-abs(s.pos.x)/7.6f);
            c+=s.base*(1-s.metal)*mix(float3(0.012,0.008,0.007),float3(0.043,0.048,0.094),skyFill);
        }
        #endif
        if(f.spotlight && !s.luminous) {
            float alignment=saturate(dot(d,normalize(f.camera.forward.xyz)));
            float falloff=smoothstep(0.928f,0.999f,alignment)/(1+s.distance*s.distance);
            float light=saturate(dot(-d,s.n))*falloff;
            c+=float3(13.5,11.8,9.7)*light*(s.base*(1-0.92f*s.metal)+0.012f);
        }
        #if COURT
        // Smooth glazes and the polished traffic lane also reflect the real court.
        if(!s.luminous && !s.cloth && (s.metal>0 || s.rough<0.44f)) {
            float gloss=s.metal>0 ? s.metal : 1-smoothstep(0.32f,0.44f,s.rough);
            c+=gloss*specularPath(scene,s,d,xi,false);
        }
        #else
        if(s.metal>0.8f || s.glass) c+=specularPath(scene,s,d,xi,false);
        #endif
        if(s.glass) {
            c+=specularPath(scene,s,d,xi,true);
            s.metal=1; // Fully resolved here; exclude from diffuse reconstruction.
        }
        if(s.leaf>0) c+=s.base*float3(0.18,0.225,0.11);
    }
    direct.write(half4(half3(c),half(s.object)),xy);
    surface.write(half4(half3(s.n),half(s.distance)),xy);
    pigment.write(half4(half3(s.base*(1-s.metal)),half(s.metal)),xy);
}

// Project the actual material point, including rigid motion. A missing or
// disoccluded point must start a fresh lighting history.
float2 previousPixel(float3 pos, uint object, constant Frame &f,
                     device const Instance *instances, device const Instance *last,
                     float2 size, thread float &distance) {
    if(object) {
        Instance a=instances[object-1], b=last[object-1];
        float3 local=transpose(a.matrix())*(pos-float3(a.p));
        pos=b.matrix()*local+float3(b.p);
    }
    float3 v=pos-f.previous.eye.xyz;
    distance=length(v);
    float z=dot(v,f.previous.forward.xyz);
    if(z<=0) return -1;
    float2 xy=float2(dot(v,f.previous.right.xyz),-dot(v,f.previous.up.xyz));
    return size*0.5f-f.priorJitter+xy*(0.5f*size.y*length_squared(f.previous.forward.xyz)/z);
}
float3 ambient(float3 n) {
    return mix(float3(0.13,0.102,0.07),float3(0.24,0.34,0.53),saturate(n.y*0.5f+0.5f));
}
kernel void bounce(instance_acceleration_structure world [[buffer(0)]],
                   device const Instance *instances [[buffer(3)]],
                   device const float4 *vertices [[buffer(4)]],
                   device const uint *offset [[buffer(5)]],
                   constant Frame &f [[buffer(6)]],
                   device const Instance *last [[buffer(7)]],
                   texture2d<half,access::read> direct [[texture(0)]],
                   texture2d<half,access::read> surface [[texture(1)]],
                   texture2d<half,access::read> pigment [[texture(2)]],
                   texture2d<half,access::read> oldSurface [[texture(3)]],
                   texture2d<half,access::read> oldLight [[texture(4)]],
                   texture2d<half,access::write> light [[texture(5)]],
                   #if COURT
                   Finishes finishes [[texture(10)]],
                   #endif
                   uint2 xy [[thread_position_in_grid]]) {
    uint2 pixel=xy*2;
    float2 size=float2(surface.get_width(),surface.get_height());
    float4 hit=float4(surface.read(pixel));
    float3 n=hit.xyz;
    if(hit.w<=0 || hit.w>55 || pigment.read(pixel).w>0.8h) {
        light.write(half4(half3(ambient(n)),0),xy); return;
    }
    float3 d=direction(float2(pixel),size,f);
    float3 pos=f.camera.eye.xyz+d*hit.w;
    float2 xi=sequence(xy+uint2(131,61),f.number);
    float phi=6.2831853f*xi.x, z=2*xi.y-1;
    // Normal + uniform sphere, normalized, is cosine weighted.
    float2 a=float2(cos(phi),sin(phi))*sqrt(max(0.0f,1-z*z));
    float3 l=normalize(n+float3(a,z));
    Scene scene={world,instances,vertices,offset,f.sphereMesh,2.0f/(size.y*length(f.camera.forward.xyz))
        #if COURT
        , finishes
        #endif
    };
    Surface source=scene.trace(ray(pos,l,0.003f+hit.w*0.0004f,30.0f),false);
    float3 c;
    if(source.distance>0) {
        c=environment(source)+sunlight(scene,source,-l,sun);
        #if COURT
        if(source.luminous) c=0;  // already sampled explicitly
        c=min(c,float3(1.15f))*mix(0.52f,0.81f,smoothstep(0.0f,0.58f,source.distance));
        #else
        c=min(c,float3(1.7f));
        #endif
    } else c=sky(l)*0.63f;
    float age=1;
    if(f.number) {
        float depth;
        float2 prior=previousPixel(pos,uint(direct.read(pixel).w),f,instances,last,size,depth);
        if(all(prior>=0) && all(prior<size)) {
            uint2 q=uint2(prior*0.5f);
            float4 ref=float4(oldSurface.read(2*q));
            if(abs(ref.w-depth)<0.035f+depth*0.005f && dot(ref.xyz,n)>0.88f) {
                float4 history=float4(oldLight.read(q));
                age=min(16.0f,history.w+1);
                c=mix(history.xyz,c,1/age);
            }
        }
    }
    light.write(half4(half3(c),half(age)),xy);
}

// At one sample per 8x8 tile, walk just the humid foreground. Sun shafts
// use the same blockers as surface shadows. Also collect light above white
// for a small optical halo around the sun's reflection.
kernel void mist(instance_acceleration_structure world [[buffer(0)]],
                 device const Instance *instances [[buffer(3)]],
                 constant Frame &f [[buffer(6)]],
                 texture2d<half,access::read> direct [[texture(0)]],
                 texture2d<half,access::read> surface [[texture(1)]],
                 texture2d<half,access::write> air [[texture(9)]],
                 uint2 xy [[thread_position_in_grid]]) {
    float2 size=float2(surface.get_width(),surface.get_height());
    uint2 pixel=min(xy*8+4,uint2(size)-1);
    float3 d=direction(float2(pixel),size,f);
    float maxDist=surface.read(pixel).w;
    float length=maxDist>0 ? min(42.0f,maxDist):42.0f;
    float light=0;
    Tracer t; t.assume_geometry_type(geometry_type::triangle);
    t.accept_any_intersection(true);
    float jitter=hash2(float2(xy)+0.5f);
    constexpr int steps=COURT ? 32 : 8;
    for(int k=0;k<steps;k++) {
        float3 p=f.camera.eye.xyz+d*((k+jitter)*length/steps);
        if(p.y>23) continue;
        ray r(p,sun,0.01f,40.0f);
        if(t.intersect(r,world,1u).type==intersection_type::none) light+=1;
    }
    float3 bright=0;
    for(uint y=0;y<8;y+=2) for(uint x=0;x<8;x+=2) {
        float3 src=float3(direct.read(min(8*xy+uint2(x,y),uint2(size)-1)).xyz);
        bright+=max(src-1.6f,0.0f);
    }
    #if COURT
    // Separate lens scatter from luminous fog. Integrate inverse-square
    // falloff analytically along the visible path, testing the nearest point
    // for occlusion. Thin haze, not a second image of the light source.
    float3 scatter=bright*(0.005f/16);
    for(int j=0;j<LIGHT_COUNT;j++) {
        float3 delta=float3(instances[j].p)-f.camera.eye.xyz;
        float z=dot(delta,d);
        float3 perpendicular=delta-z*d;
        float r2=dot(perpendicular,perpendicular);
        if(r2>9 || z<-3 || z>length+3) continue;
        float3 toward=delta-clamp(z,0.0f,max(0.0f,length-0.015f))*d;
        float dist=sqrt(dot(toward,toward));
        if(dist>GLOBE_RADIUS && t.intersect(ray(float3(instances[j].p),-toward/dist,0.001f,dist),world,1u).type!=intersection_type::none) continue;
        float b=rsqrt(r2+square(GLOBE_RADIUS));
        float integral=b*(atan((length-z)*b)+atan(z*b));
        scatter+=float3(7.85,2.18,0.235)*(square(GLOBE_RADIUS)*0.0034f*integral*(1-smoothstep(1.0f,9.0f,r2)));
    }
    air.write(half4(half3(scatter),half(light/steps)),xy);
    #else
    air.write(half4(half3(bright/16),half(light/steps)),xy);
    #endif
}
float3 film(float3 x) {
    // Shoulder in linear HDR, then sRGB output. Preserve warm highlights.
    x=max(0.0f,x*0.91f);
    float3 c=saturate((x*(2.51f*x+0.03f))/(x*(2.43f*x+0.59f)+0.14f));
    return powr(c,float3(1/2.2f));
}
kernel void resolve(constant Frame &f [[buffer(6)]],
                    texture2d<half,access::read> direct [[texture(0)]],
                    texture2d<half,access::read> surface [[texture(1)]],
                    texture2d<half,access::read> pigment [[texture(2)]],
                    texture2d<half,access::read> light [[texture(5)]],
                    texture2d<half,access::sample> air [[texture(9)]],
                    texture2d<half,access::write> current [[texture(11)]],
                    uint2 xy [[thread_position_in_grid]]) {
    float2 size=float2(current.get_width(),current.get_height());
    float4 hit=float4(surface.read(xy));
    float3 n=hit.xyz;
    float4 base=float4(pigment.read(xy)), source=float4(direct.read(xy));
    float3 color=source.xyz;
    #if COURT
    // Filter the noisy reflection on cast metal, never mirror props or glass.
    // Fractional metallic coverage distinguishes the alloys from polished props.
    if(base.w>0.58f && base.w<1.0f) {
        float total=1;
        for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++) {
            if(x==0 && y==0) continue;
            uint2 p=uint2(clamp(int2(xy)+int2(x,y),int2(0),int2(size)-1));
            float4 ref=float4(surface.read(p));
            float w=saturate(21*dot(ref.xyz,n)-20)*saturate(1-abs(ref.w-hit.w)/(0.003f+hit.w*0.004f));
            w*=saturate(1-abs(float(pigment.read(p).w)-base.w)*5);
            color+=w*float3(direct.read(p).xyz);
            total+=w;
        }
        color/=total;
    }
    #endif
    if(hit.w>0) {
        float3 d=direction(float2(xy),size,f);
        float3 pos=f.camera.eye.xyz+d*hit.w;
        if(base.w<0.8f) {
            float3 indirect=ambient(n)*0.08f;
            float weight=0.08f;
            if(hit.w<55) {
                constexpr int radius=COURT ? 2 : 1;
                for(int y=-radius;y<=radius;y++) for(int x=-radius;x<=radius;x++) {
                    int2 q=clamp(int2(xy/2)+int2(x,y),int2(0),(int2(size)-1)/2);
                    float4 nearby=float4(surface.read(uint2(q*2)));
                    float4 sample=float4(light.read(uint2(q)));
                    float dz=abs(nearby.w-hit.w)/(0.02f+0.006f*hit.w);
                    float w=square(saturate(3*dot(nearby.xyz,n)-2))/(1+dz*dz);
                    w*=min(1.0f,sample.w*0.25f);
                    weight+=w;
                    indirect+=w*sample.xyz;
                }
            }
            color+=base.xyz*indirect/weight;
        }
        constexpr sampler linearAir(coord::pixel,filter::linear,address::clamp_to_edge);
        float2 at=(float2(xy)+0.5f)/8;
        float4 volume=float4(air.sample(linearAir,at))*0.32f;
        for(int x=-1;x<=1;x+=2) for(int y=-1;y<=1;y+=2)
            volume+=float4(air.sample(linearAir,at+float2(x,y)*0.95f))*0.17f;
        float shaft=min(hit.w,42.0f)*volume.w*(0.00072f+0.005f*powr(saturate(dot(d,sun)),6.0f));
        #if COURT
        shaft=min(hit.w,30.0f)*volume.w*(0.00225f+0.018f*powr(saturate(dot(d,sun)),6.0f));
        color=film(haze(color,hit.w,d,pos.y)+daylight*shaft+volume.xyz);
        #else
        color=film(haze(color,hit.w,d,pos.y)+daylight*shaft+volume.xyz*0.095f);
        #endif
    } else color=film(color);
    current.write(half4(half3(color),half(base.w)),xy);
}

// Reconstruct on the display grid, not the jittered ray grid. The current
// frame and its neighbourhood are in the same display space as history.
// Five bilinear taps approximate Catmull-Rom without the four far corners.
float3 resampleHistory(texture2d<half,access::sample> history, float2 p) {
    constexpr sampler linear(coord::pixel,filter::linear,address::clamp_to_edge);
    float2 center=floor(p-0.5f)+0.5f, t=p-center;
    float2 left=-0.5f*t*(1-t)*(1-t), right=-0.5f*t*t*(1-t);
    float2 middle=1-left-right;
    float2 mid=center+(t*(0.5f+t*(2-1.5f*t)))/middle;
    float3 c=float3(history.sample(linear,mid).xyz)*(middle.x*middle.y);
    c+=float3(history.sample(linear,float2(center.x-1,mid.y)).xyz)*(left.x*middle.y);
    c+=float3(history.sample(linear,float2(center.x+2,mid.y)).xyz)*(right.x*middle.y);
    c+=float3(history.sample(linear,float2(mid.x,center.y-1)).xyz)*(middle.x*left.y);
    c+=float3(history.sample(linear,float2(mid.x,center.y+2)).xyz)*(middle.x*right.y);
    return c/(1-(left.x+right.x)*(left.y+right.y));
}

kernel void reconstruct(constant Frame &f [[buffer(6)]],
                        device const Instance *last [[buffer(7)]],
                        device const Instance *instances [[buffer(3)]],
                        texture2d<half,access::read> direct [[texture(0)]],
                        texture2d<half,access::read> surface [[texture(1)]],
                        texture2d<half,access::read> oldSurface [[texture(3)]],
                        texture2d<half,access::sample> history [[texture(6)]],
                        texture2d<half,access::write> next [[texture(7)]],
                        texture2d<half,access::write> out [[texture(8)]],
                        texture2d<half,access::read> current [[texture(11)]],
                        uint2 xy [[thread_position_in_grid]]) {
    int2 size=int2(current.get_width(),current.get_height());
    float3 sum=0, squares=0, color=0;
    float weight=0;
    float nearest=1200, farthest=0;
    uint2 anchor=xy;
    for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++) {
        uint2 q=uint2(clamp(int2(xy)+int2(x,y),int2(0),size-1));
        float3 c=float3(current.read(q).xyz);
        sum+=c;
        squares+=c*c;
        float2 offset=float2(x,y)+f.jitter;
        float w=exp2(-3.55f*length_squared(offset));
        weight+=w;
        color+=w*c;

        // A thin foreground silhouette owns the motion of the covered pixel,
        // even on frames when the centre ray passes through a gap.
        float depth=surface.read(q).w;
        if(depth<=0) depth=1200;
        if(depth<nearest) { nearest=depth; anchor=q; }
        farthest=max(farthest,depth);
    }
    color/=weight;
    if(f.number) {
        float2 dims=float2(size);
        bool edge=farthest-nearest>0.015f*nearest+0.01f;
        if(!edge) anchor=xy;
        float dist=surface.read(anchor).w;
        float3 d=direction(float2(anchor),dims,f);
        float3 p=dist>0 ? f.camera.eye.xyz+d*dist : f.previous.eye.xyz+d*1200;
        uint object=uint(direct.read(anchor).w);
        float depth;
        float2 prior=previousPixel(p,object,f,instances,last,dims,depth);
        // previousPixel addresses jittered raw hits. The stored colour is
        // already centred: use only geometric motion to transport history.
        float2 motion=prior+f.priorJitter-(float2(anchor)+0.5f+f.jitter);
        float2 uv=float2(xy)+0.5f+motion;
        if(all(uv>=0) && all(uv<dims) && all(prior>=0) && all(prior<dims)) {
            float old=oldSurface.read(uint2(prior)).w;
            bool matched=dist>0 ? abs(old-depth)<0.02f+depth*0.008f : old==0;
            // Keep mixed coverage (leaves, fine chains, distant silhouettes)
            // across alternating hits. Reject newly uncovered flat surfaces.
            if(matched || edge) {
                float3 mean=sum/9;
                float3 deviation=sqrt(max(0.0f,squares/9-mean*mean));
                float3 delta=resampleHistory(history,uv)-mean;
                float3 bounds=deviation*(edge ? 1.15f : 1.55f)+0.012f;
                float3 ratio=abs(delta)/bounds;
                float3 clipped=mean+delta/max(1.0f,max(ratio.x,max(ratio.y,ratio.z)));
                float keep=0.92f/(1+0.022f*length(motion));
                if(!matched) keep*=object!=0 ? 0.28f : 0.89f;
                if(current.read(xy).w>0.8h) keep=min(keep,0.68f);
                color=mix(color,clipped,keep);
            }
        }
    }
    next.write(half4(half3(color),1),xy);
    #if !COURT
    out.write(half4(half3(color),1),xy);
    #endif
}

#if COURT
// Refract the view behind the hot air, after temporal reconstruction so
// history cannot average out the convection. A vertical ellipsoid above
// each moving globe bounds the path through its plume. Depth clips the path.
kernel void heat(constant Frame &f [[buffer(6)]],
                 device const Instance *instances [[buffer(3)]],
                 texture2d<half,access::read> surface [[texture(1)]],
                 texture2d<half,access::sample> color [[texture(7)]],
                 texture2d<half,access::write> out [[texture(8)]],
                 uint2 xy [[thread_position_in_grid]]) {
    float2 size=float2(out.get_width(),out.get_height());
    float3 d=direction(float2(xy)-f.jitter,size,f);
    float depth=surface.read(xy).w;
    if(depth<=0) depth=1200;
    float3 eye=f.camera.eye.xyz;
    float3 inv=float3(1.0,0.44,1.0)/(GLOBE_RADIUS*1.72f);
    float3 v=d*inv;
    float iv=1/dot(v,v);
    float amount=0, distanceSum=0;
    for(int j=0;j<LIGHT_COUNT;j++) {
        float3 c=float3(instances[j].p)+float3(0,GLOBE_RADIUS*3.1f,0);
        float3 a=(c-eye)*inv;
        float z=dot(a,v)*iv;
        float chord=1-length_squared(a-v*z);
        if(chord<=0) continue;
        float h=sqrt(chord*iv);
        float start=max(0.0f,z-h),end=min(depth,z+h);
        float w=max(0.0f,end-start)*chord;
        distanceSum+=w*(start+end)*0.5f;
        amount+=w;
    }
    constexpr sampler linear(coord::pixel,filter::linear,address::clamp_to_edge);
    float2 uv=float2(xy)+0.5f;
    if(amount>0) {
        float z=distanceSum/amount;
        float3 p=eye+d*z;
        float2 st=float2(p.z+0.36f*p.x,p.y);
        float t=f.time;
        st.y-=t*0.69f;
        st.x+=0.09f*noise(st*float2(5,3)+t*0.33f);
        float2 a=st*float2(17,9), b=st*float2(41,24);
        float2 flow=float2(noise(a),noise(a.yx+27.1f))-0.5f;
        flow+=0.43f*(float2(noise(b+0.29f*t),noise(b.yx+5.73f))-0.5f);
        float power=(1-exp(-amount*2.7f))*saturate((depth-z)*1.8f)*saturate(5.5f/max(0.01f,z));
        float2 warped=uv+flow*float2(0.014f,0.008f)*size.y*power;
        // Reject the whole bilinear footprint across foreground edges.
        // Pulling just the edge of a hot globe makes a second bright outline.
        float2 at=floor(warped-0.5f);
        float nearest=1200;
        for(int i=0;i<2;i++) for(int j=0;j<2;j++) {
            float sampleZ=surface.read(uint2(clamp(at+float2(i,j),0.0f,size-1))).w;
            if(sampleZ>0) nearest=min(nearest,sampleZ);
        }
        uv=mix(uv,warped,smoothstep(z+0.12f,z+0.46f,nearest));
    }
    out.write(color.sample(linear,uv),xy);
}
#endif
