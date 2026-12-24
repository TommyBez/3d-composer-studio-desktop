#include <metal_stdlib>
using namespace metal;

struct Camera {
    float4 canvas;     // pixels, perspective, perspective
    float4 timing;     // time, score position, attack, drift
    float4 center;     // pan, bloom, colourway
    float4 look;       // rings, roll, motion, spare
};
struct Particle {
    float4 position;
    float4 radius;
    float4 color;
    float4 detail;
};
struct Vertex {
    float4 dir;
    float4 side;
};
struct Plane {
    float4 position [[position]];
    float2 uv;
};

constant float PI = 3.14159265;
constant float TAU = 6.2831853;
constexpr sampler linearSample(coord::normalized, address::clamp_to_edge, filter::linear);
inline float2 rotate(float2 p, float a) {
    float c=cos(a), s=sin(a);
    return float2(c*p.x-s*p.y, s*p.x+c*p.y);
}
inline float hash(float2 i) {
    float3 f = fract(float3(i.xyx)*float3(0.1031,0.1030,0.0973));
    f += dot(f, f.yzx + 33.33);
    return fract((f.x+f.y)*f.z);
}
inline float noise(float2 p) {
    float2 a=floor(p), d=fract(p);
    d = d*d*(3.-2.*d);
    return mix(mix(hash(a),hash(a+float2(1,0)),d.x),mix(hash(a+float2(0,1)),hash(a+1.),d.x),d.y);
}
inline float fbm(float2 p, int octaves) {
    float result=0., a=.5;
    for(int i=0;i<octaves;i++){
        result+=a*noise(p);
        p=float2(1.61*p.x+1.23*p.y, -1.23*p.x+1.61*p.y)+float2(3.35,6.17);
        a*=.53;
    }
    return result;
}

// High frequency dust and extinction are evaluated once, off the frame path.
// The runtime shader samples this field with two very slow, independent drifts.
kernel void paintSky(texture2d<half,access::write> sky [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    uint2 size(sky.get_width(),sky.get_height());
    if(any(gid>=size)) return;
    float2 uv = (float2(gid)+.5)/float2(size);
    float2 p = (uv*2.-1.)*float2(1.98,-1.13);
    float r=length(p);
    float2 q=rotate(p, .42-.41*r);
    float2 w=1.6*q+float2(8.915,1.303);
    float2 d=float2(fbm(w*1.1,7),fbm(w*1.15+float2(19.,2.),7));
    float2 flow=w+1.7*(d-.54);
    float n=fbm(flow*1.28+3.,9);
    float wisps=fbm(3.4*flow+1.62*n,8);
    float ridges=fbm(8.5*flow+1.1*wisps,6);
    float bend = q.y+.27*sin(q.x*2.7+.13)+.68*(n-.53)+.23*(wisps-.49);
    float field = exp(-2.2*abs(bend))*smoothstep(.0,.79,n*1.12);
    float haze = exp(-2.6*abs(bend-.27));
    float veil = exp(-4.7*abs(bend+.11));
    float threads=pow(max(0.,2.2*(wisps-.31)),2.)*(.44+1.*ridges);
    float density = field*(.14+.79*threads)+.17*veil*threads+.078*haze;
    float dark = smoothstep(.19,.62,n*.64+wisps*.34+.13*abs(bend));
    float edgeCloud = smoothstep(.21,.85,fbm(q*1.35+13.,7))*exp(-1.75*abs(bend+.3));
    float gap = exp(-6.*length(p));
    float3 blue = float3(.023,.1,.79);
    float3 violet = float3(.185,.029,.66);
    float3 flame = float3(1.,.092,.225);
    float3 warm = mix(float3(.79,.055,.31),float3(1.,.22,.066),smoothstep(.5,.8,n));
    float red = smoothstep(-.77,1.03,p.x+.43*n-.32+.15*p.y);
    float3 clouds = mix(mix(blue,violet,smoothstep(-1.4,-.14,p.x)),mix(flame,warm,.53),red);
    float3 radiance = (.007+.035*haze+.01*gap)*float3(.37,.26,1.);
    radiance += (.76*dark+.24)*density*clouds;
    radiance += edgeCloud*float3(.065,.009,.12);
    radiance += (.23+threads)*field*float3(.012,.036,.13)*(1.-red);
    radiance += .18*exp(-3.1*length(p-float2(.04,-.11)))*float3(.45,.095,.64);
    radiance += .13*sqrt(max(.0,veil))*threads*threads*clouds;
    radiance *= .74*(.2+.8*dark)*(1.-.4*smoothstep(.55,1.58,r));
    radiance *= 1.-.7*gap;
    sky.write(half4(half3(radiance),half(n)),gid);
}

vertex Plane fullscreen(uint n [[vertex_id]]) {
    float2 p=float2((n<<1)&2,n&2);
    return {float4(p*float2(2.,-2.)+float2(-1.,1.),0.,1.),p};
}
inline float stars(float2 uv, float scale, float size, float threshold, float t) {
    float2 p=uv*scale;
    float2 cell=floor(p);
    float seed=hash(cell);
    float2 jitter=float2(hash(cell+4.3),hash(cell+7.13));
    float2 f=(fract(p)-.08-.84*jitter)*size;
    float power = pow(saturate((seed-threshold)/(1.-threshold)),1.6);
    float l=dot(f,f);
    float sparkle=0.73+.27*cos(seed*19571.+t*(.68+jitter.x));
    float glint=exp(-0.57*abs(f.x)-6.8*abs(f.y))+exp(-1.2*abs(f.y)-9.*abs(f.x));
    return power*sparkle*(exp(-l*1.9)+.038*exp(-l*.066)+.57*glint*power);
}
inline float3 palette(float3 color,float mode) {
    if(mode<.5) return color;
    if(mode<1.5) return color.brg*float3(.14,.81,.97)+float3(0.,.05,1.)*color.b*.92;
    return color.brg*float3(1.2,.26,.41)+float3(1.,.36,.1)*color.r*.85;
}
fragment half4 background(Plane in [[stage_in]],constant Camera& u [[buffer(0)]],texture2d<half> sky [[texture(0)]]) {
    float2 p = (in.uv-.5)*float2(2.,-2.) - u.center.xy;
    float aspect = u.canvas.x/u.canvas.y, motion=u.timing.w;
    float2 plane=float2(p.x*aspect,p.y);
    bool haloMode = u.center.w>2.5;
    float2 coord=plane*float2(min(.226,.48/aspect),-.393)+.5;
    float2 drift=.007*float2(sin(motion*.042),cos(motion*.069));
    float4 fog=float4(sky.sample(linearSample,coord+drift));
    float3 color=palette(fog.rgb,u.center.w);
    float2 q=p/u.canvas.zw;
    float r=max(length(q),.001), a=atan2(q.y,q.x);
    float2 s=rotate(plane,.002*motion);
    float sparkle=stars(s+1.42,95.,7.5,.84,motion)+stars(.97*s,29.,15.,.85,motion)*1.6;
    float flares=stars(.89*s-.421,12.,19.,.86,motion);
    color += float3(.67,.69,1.)*sparkle*(.43+.75*fog.w);
    color += (1.3*flares)*mix(float3(.4,.72,1.),float3(1.,.54,.48),fog.w);
    if(haloMode) {
        float2 flow=rotate(plane,.31+.11*sin(.19*motion));
        float mist = .5+.5*fast::sin(1.63*flow.x-.69*flow.y+fog.w*2.9+.43*cos(.18*motion));
        float wash=.3+.68*mist+.47*fog.w;
        float3 violet=float3(.133,.026,.64);
        float3 orchid=float3(.66,.042,.41);
        float3 cold=float3(.04,.19,.68);
        color=mix(orchid,violet,smoothstep(-1.3,1.05,flow.x+(.54-fog.w)*.69));
        color=mix(color,cold,.67*smoothstep(.35,1.23,flow.y+.13*flow.x));
        color*=wash*.74;
        color+=float3(.24,.041,.19)*exp(-1.8*r)+fog.rgb*.13;
        color+=float3(.26,.35,.61)*(sparkle*.17+flares*.71);
    }
    float px=2./(u.canvas.y*u.canvas.w);
    float3 blue=float3(.28,.65,1.55),pink=float3(1.35,.245,.44);
    float3 rim=palette(mix(blue,pink,.5+.48*cos(a-.41)),u.center.w);
    if(haloMode) rim=mix(float3(.025,.68,1.99),float3(.24,1.07,1.81),.5+.5*sin(a*2.-.42*motion));
    float attack=u.timing.z;
    // Perspective markers. The beat counter drives the travelling pulse in each circle.
    if(u.look.x>.5) {
        float train = 0.;
        float glows = 0.;
        for(int i=0;i<13;i++){
            float z = 1.24+.59*(float(i)-fract(u.timing.y));
            float ring = 1./z;
            float angle = a + .29*motion + 1.17*log(z);
            float spec = pow(max(.0,cos(3.*angle+.71*z)),46.);
            float fade = smoothstep(.65,1.24,z)*(1.-smoothstep(3.8,8.65,z));
            float dist=abs(r-ring);
            float opacity = .22+.24*cos(angle*3.)*cos(angle*3.)+1.4*spec;
            if (haloMode) opacity*=.96+.38*sin(4.*angle-z);
            float stroke=1.-smoothstep(0.,px*(haloMode ? 2.25:1.66),dist);
            train+=stroke*fade*opacity*(.56+.42*ring);
            glows+=fade*opacity*exp(-dist*105.)*.17;
        }
        float scan = a - .16*motion + u.look.y;
        float hit = abs(r-1./1.24);
        float tick = fract(scan*128./TAU+.5);
        float dashes = smoothstep(.445,.49,abs(tick-.5));
        float pulses = pow(.5+.5*cos(scan*4.),25.);
        float halo = .22+.08*cos(scan*2.)+.5*pulses+.22*attack;
        train += halo*(1.-smoothstep(.0008,px*2.+.001,hit));
        train += (.115+.18*pulses)*(1.-smoothstep(0.,1.3*px,abs(hit-.017)));
        train += dashes * .22*(1.-smoothstep(.001,.008,abs(r-.839)));
        if (haloMode) {
            float orbit=fract(.63662*scan+.5)-.5;
            float dotDist=length(float2(orbit*1.25,hit));
            float segments = pow(saturate(cos(4.*scan)),25.);
            train+=segments*smoothstep(0.,1.,.51+attack)*exp(-hit*87.)*.87;
            train+=.83*exp(-dotDist*190.)+.198*exp(-180.*abs(dotDist-.034));
            glows+=segments*exp(-hit*27.)*.18;
        }
        color += rim*(train+glows+halo*.26*exp(-hit*50.));
    }
    // A distant glowing resonator, a point light and a restrained anamorphic streak.
    float2 c=q*float2(1.24,1.);
    float d=length(c);
    float flare=exp(-abs(c.y)*270.-abs(c.x)*3.9);
    float haze=exp(-d*7.);
    float3 core=palette(float3(1.15,.42,.71),u.center.w);
    color+=core*(.087+.094*attack)*haze;
    color+=mix(core,float3(.82,.78,1.),.24)*(.21*flare+.134*exp(-92.*abs(d-.067))+.23*exp(-d*28.));
    color+=float3(.78,.72,1.)*(2.6+.64*attack)*exp(-d*138.);
    color*=1.-(haloMode ? .35:.61)*smoothstep(.36,1.58,length((in.uv-.5)*2.));
    return half4(half3(color),1.);
}

struct Solid {
    float4 clip [[position]];
    float3 local;
    float3 normal;
    float3 eye;
    half4 pigment;
    float4 material;
};

vertex Solid solidVertex(uint index [[vertex_id]],uint instanceID [[instance_id]],
                          constant Camera& u [[buffer(0)]], device Vertex* grid [[buffer(1)]],device Particle* notes [[buffer(2)]]) {
    Particle note=notes[instanceID];
    Vertex v=grid[index];
    float3 d=normalize(v.dir.xyz);
    float3 p=v.side.xyz*(note.radius.xyz-note.radius.w)+note.radius.w*d;
    float z=note.position.z+p.z, angle=note.position.w*log(max(.1,z));
    float2 radial=normalize(note.position.xy);
    float2 l=rotate(float2(p.y,p.x),note.detail.z);
    float2 n=rotate(float2(d.y,d.x),note.detail.z);
    float2 pos=l.x*radial+l.y*float2(-radial.y,radial.x);
    float2 face=n.x*radial+n.y*float2(-radial.y,radial.x);
    float2 lens=float2(u.canvas.z*u.canvas.x/(u.canvas.w*u.canvas.y),1.);
    float2 shape=rotate(pos,angle);
    float2 opticalAxis=rotate(radial,angle);
    if(note.detail.x == 1.) {
        float2 delta = opticalAxis*lens*p.z*(.44/note.position.z);
        shape += delta;
    }
    pos=rotate(note.position.xy,angle)*lens+shape;
    face=rotate(face,angle);
    float slope=note.position.w*dot(float2(-pos.y,pos.x),face)/z;
    float3 normal=normalize(float3(face,d.z-slope));
    Solid out;
    out.clip=float4(pos*u.canvas.zw/lens+u.center.xy*z,.10,z);
    out.local=p/max(note.radius.xyz,float3(.001));
    out.normal=normal;
    out.eye=float3(.59*pos,z);
    out.pigment=half4(note.color);
    out.material=note.detail;
    return out;
}

fragment half4 solidFragment(Solid in [[stage_in]],constant Camera &u [[buffer(0)]]) {
    float3 n=normalize(in.normal), v=normalize(-in.eye);
    float3 r=reflect(-v,n);
    float facing=saturate(dot(n,v)),fresnel=pow(1.-facing,3.);
    float z=in.eye.z;
    float3 base=pow(float3(in.pigment.rgb),float3(2.75));
    float3 deep=pow(base,float3(1.57))*.038;
    float3 soft=mix(base,sqrt(base),.34);
    float3 key=normalize(float3(-.35,.81,-.23));
    float3 bounce=normalize(float3(.74,-.39,.5));
    float3 centerLight=normalize(float3(-in.eye.xy,.4));
    float variation=.96+.09*in.material.w;
    float lightA=saturate(dot(n,key)), lightB=saturate(dot(n,bounce)),sub=saturate(dot(n,centerLight));
    float wide=pow(saturate(dot(r,key)),18.);
    float glint=pow(saturate(dot(r,key)),95.);
    float strip=exp(-44.*abs(r.y-.42-.29*r.x))*smoothstep(-.87,.31,r.x);
    float line=exp(-33.*abs(r.x+.41+.29*r.y));
    float rim=exp(-17.*abs(r.y+.65));
    float front=1.-smoothstep(-.97,-.66,in.local.z);
    float light=.022+.91*lightA+.018*lightB+.11*sub;
    float3 col=deep+base*light*float3(.97,.94,1.);
    float glass = step(1.5,in.material.x);
    float edge = max(abs(in.local.x),abs(in.local.y));
    col += (.037+.12*glass)*soft*smoothstep(.81,1.,edge);
    col += soft*front*(.25+.075*sub);
    col += (.076+glass*.068)*base*(1.-in.local.z);
    float band=dot(r,normalize(float3(.21,.82,-.7)));
    float panel=pow(saturate(1.-abs(band-.53)*4.),2.);
    float fill=smoothstep(-.78,-.60,band)*(1.-smoothstep(-.48,-.41,band));
    col+=mix(soft,float3(1.,.98,.96),.78)*(panel*.95+fill*.45);
    col *= variation;
    col *= .73+.27*abs(sin(n.y*3.+n.z+.1*in.material.w));
    col += (.2*soft+.43*float3(.94,.91,1.))*(fresnel*1.1+strip*1.85+line*.51+rim*.49+wide*.73+glint*2.2);
    col += (.196*soft+.008)*(.31+1.48*front)*in.material.y;
    col += soft*fresnel*.48;
    col *= float(in.pigment.w);
    float depth=exp(-.085*(z-1.));
    col=col*depth+float3(.082,.039,.127)*(1.-depth);
    return half4(half3(col),1.);
}

// Analytic light at the front of a note as it crosses the beat circle.
// Quads whose strike is over collapse before rasterization.
struct Hit {
    float4 position [[position]];
    float2 uv;
    half4 pigment;
    float age;
};
vertex Hit hitVertex(uint index [[vertex_id]], uint instanceID [[instance_id]],
                     constant Camera& u [[buffer(0)]],device Particle* notes [[buffer(2)]]) {
    Particle note=notes[instanceID];
    float weight=note.detail.y*u.center.z;
    if (weight<.025) return {float4(0.,0.,0.,1.),float2(0.),half4(0.h),0.};
    float2 uv=float2(index&1,(index>>1)&1)*2.-1.;
    float z=note.position.z-note.radius.z;
    float angle=note.position.w*log(max(.1,z));
    float2 center=rotate(note.position.xy,angle)*u.canvas.zw/z+u.center.xy;
    float age=saturate((1.24-z)*4.3);
    float radius=(.135+note.radius.x*.54)*(1.+age*.44)*u.canvas.w;
    float2 size=radius*float2(u.canvas.y/u.canvas.x,1.);
    float3 hue=pow(note.color.rgb,float3(2.2));
    return {float4(center+size*uv,0.,1.),uv,half4(half3(hue),half(weight*note.color.w)),age};
}
fragment half4 hitFragment(Hit in [[stage_in]],constant Camera &u [[buffer(0)]]) {
    float2 f=in.uv;
    float d=length(f);
    float beam=exp(-6.*abs(f.x)-74.*abs(f.y));
    float spark=exp(-13.*abs(f.x)-34.*abs(f.y))+.23*exp(-53.*abs(f.x)-9.*abs(f.y));
    float ring=exp(-82.*abs(d-.31-.46*in.age))*(1.-in.age);
    float3 hue=mix(float3(in.pigment.rgb),float3(.027,.565,1.5),u.center.w>2.5 ? .80:.0);
    float3 col=hue*(.46*exp(-5.*d)+.33*exp(-34.*d*d)+.18*ring);
    col+=mix(hue,float3(1.),.61)*(.93*beam+1.6*spark);
    return half4(half3(col)*in.pigment.w,0.h);
}
fragment half4 extractBloom(Plane in [[stage_in]], texture2d<half> source [[texture(0)]]) {
    float2 px=1./float2(source.get_width(),source.get_height());
    half3 sum=0;
    for(int i=0;i<4;i++){
        float2 offset=float2((i&1)*2-1,(i>>1)*2-1);
        // Limit the radiance passed into the wide kernel. An isolated
        // subpixel specular highlight must not wash out the whole chord.
        half3 c=clamp(source.sample(linearSample,in.uv+offset*px).rgb,0.h,3.8h);
        half peak=max(c.x,max(c.y,c.z));
        sum += c*smoothstep(.29h,1.19h,peak);
    }
    return half4(.25h*sum,1.h);
}
fragment half4 resolveScene(Plane in [[stage_in]],constant Camera& u [[buffer(0)]],texture2d<half> scene [[texture(0)]],texture2d<half> bloom [[texture(1)]]) {
    float2 uv=in.uv;
    float3 c=float3(scene.sample(linearSample,uv).rgb);
    c+=float3(bloom.sample(linearSample,uv).rgb)*u.center.z*.49;
    c = clamp(c-.001,0.,24.);
    float3 curve=saturate((c*(1.82*c+.06))/(c*(1.78*c+.72)+.15));
    float3 output=pow(curve,float3(.4545));
    float grain=(hash(floor(in.position.xy))-.5)*.021;
    output+=grain+float3(.012,.009,.02);
    return half4(half3(output),1.h);
}
