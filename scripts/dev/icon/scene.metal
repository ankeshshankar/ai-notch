// The app icon: the host from the notch's room, looking up at the notch. Path traced; render.swift runs it.
#include <metal_stdlib>
using namespace metal;
#define DEEP 1.9f
#define PI 3.14159265f
struct U { uint frame; uint size; float exposure; float pad; };
struct Mat { float3 alb; float rough; float3 emi; float coat; };
struct Ch { float3 pos; float s; float ry; float flip; int ears; float3 col; float3 look; float mouth; };
struct Lt { float3 pos; float r; float3 I; float cone; };   // cone>0: beam along x
static uint pcg(thread uint &s){ s=s*747796405u+2891336453u; uint w=((s>>((s>>28u)+4u))^s)*277803737u; return (w>>22u)^w; }
static float rnd(thread uint &s){ return float(pcg(s))/4294967296.0f; }
static float h31(float3 p){ p=fract(p*.1031f); p+=dot(p,p.zyx+31.32f); return fract((p.x+p.y)*p.z); }
static float vn(float3 p){ float3 i=floor(p),f=fract(p); f=f*f*(3-2*f);
  float a=mix(mix(mix(h31(i),h31(i+float3(1,0,0)),f.x),mix(h31(i+float3(0,1,0)),h31(i+float3(1,1,0)),f.x),f.y),
              mix(mix(h31(i+float3(0,0,1)),h31(i+float3(1,0,1)),f.x),mix(h31(i+float3(0,1,1)),h31(i+float3(1,1,1)),f.x),f.y),f.z); return a; }
static float fbm(float3 p){ return .5f*vn(p)+.27f*vn(p*2.03f)+.15f*vn(p*4.1f)+.08f*vn(p*8.2f); }
static float smin(float a,float b,float k){ float h=max(k-abs(a-b),0.f)/k; return min(a,b)-h*h*k*.25f; }
static float sdRB(float3 p,float3 b,float r){ float3 q=abs(p)-b+r; return length(max(q,0.f))+min(max(q.x,max(q.y,q.z)),0.f)-r; }
static float cap(float3 p,float3 a,float3 b,float r1,float r2){ float3 pa=p-a,ba=b-a; float h=saturate(dot(pa,ba)/dot(ba,ba)); return length(pa-ba*h)-mix(r1,r2,h); }
static float cyl(float3 p,float r,float h,float rd){ float2 d=abs(float2(length(p.xz),p.y))-float2(r,h)+rd; return min(max(d.x,d.y),0.f)+length(max(d,0.f))-rd; }
static float2 op(float2 a,float d,float id){ return d<a.x?float2(d,id):a; }

// ---------------------------------------------------------------- scenes
#define NCH 1
constant Ch CH[1]={{float3(0,-.02,0),1.0,0,0,1,float3(.90,.27,.16),float3(0,.42,1),0}};
#define NL 2
constant Lt LT[2]={{float3(-3.2,4.4,4.2),1.1,float3(50,45,38),0},{float3(3.4,1.6,-.2),.6,float3(12,8,4.6),0}};
constant float VOL=0; constant float3 CO=float3(0,.84,6), CT=float3(0,.82,0); constant float FOV=.72/6.0;

static float3 loc(constant Ch &c,float3 p){ float3 q=(p-c.pos)/c.s; float a=c.ry; q.xz=float2(q.x*cos(a)-q.z*sin(a),q.x*sin(a)+q.z*cos(a)); if(c.flip>.5f) q.y=-q.y; return q; }
static float bodyD(float3 q,int ears){
  float bb=length(q-float3(0,.65,0)); if(bb>1.5f) return bb-1.15f;
  float s=mix(1.06f,.84f,smoothstep(0.f,1.1f,q.y)); float3 r=float3(q.x/s,q.y,q.z/s);
  float d=sdRB(r-float3(0,.52,0),float3(.47,.52,.40),.30)*.84f; float3 m=float3(abs(q.x),q.y,q.z);
  if(ears==0) d=smin(d,cap(m,float3(.19,.95,0),float3(.235,1.36,-.02),.10,.085),.09f);
  if(ears==1) d=smin(d,length((m-float3(.31,1.0,0))*float3(1,1,1.35))/1.35f-.125f,.07f);
  if(ears==2) d=smin(d,cap(m,float3(.27,.86,0),float3(.40,1.20,0),.17,.035),.06f);
  if(ears==3) d=smin(d,cap(q,float3(0,1,0),float3(0,1.27,0),.045,.03),.07f);
  d=smin(d,cap(m,float3(.47,.36,.12),float3(.55,.14,.34),.115,.12),.05f);
  return d; }
static float eyeD(float3 q){ float3 m=float3(abs(q.x),q.y,q.z); return length(m-float3(.205,.66,.265))-.18f; }

static float2 envMap(float3 p){
  float2 r=float2(1e5,0);
  float2 c=float2(p.z+1.1f,p.y+1.2f); r=op(r,min(c.x,c.y),2);
  return r; }

static float2 map(float3 p){
  float2 r=envMap(p);
#if NCH>0
  for(int i=0;i<NCH;i++){ float3 q=loc(CH[i],p); float s=CH[i].s; r=op(r,bodyD(q,CH[i].ears)*s,20+i*4); r=op(r,eyeD(q)*s,21+i*4);
    if(CH[i].mouth>.5f) r=op(r,(length((q-float3(0,.43,.392))/float3(.050,.060,.030))-1.f)*.03f*s,22+i*4);
    else { float3 mq=q-float3(0,.47,.40); float md=length(float2(length(float2(mq.x,min(mq.y,0.f)))-.055f,mq.z))-.013f; md=mq.y>0?length(float3(abs(mq.x)-.055f,mq.y,mq.z))-.013f:md; r=op(r,md*s,22+i*4);} 
    if(CH[i].ears==3) r=op(r,(length(q-float3(0,1.35,0))-.093f)*s,23+i*4); }
#endif
  return r; }
static float3 nrm(float3 p){ float2 e=float2(1,-1)*.0007f; return normalize(e.xyy*map(p+e.xyy).x+e.yyx*map(p+e.yyx).x+e.yxy*map(p+e.yxy).x+e.xxx*map(p+e.xxx).x); }
static float2 marchS(float3 o,float3 d,float tm){ float t=.002f; for(int i=0;i<170;i++){ float2 h=map(o+d*t); if(h.x<.0004f+.00008f*t) return float2(t,h.y); t+=h.x*.92f; if(t>tm) break; } return float2(-1,0); }
static float2 march(float3 o,float3 d,float tm){ float2 h=marchS(o,d,tm);
  return h; }
static bool vis(float3 o,float3 d,float tm){ float t=.004f; for(int i=0;i<90;i++){ float h=map(o+d*t).x; if(h<.0004f) return false; t+=max(h*.95f,.002f); if(t>tm) return true; } return true; }

static float3 sky(float3 d){
  return mix(float3(.55,.42,.32),float3(1.0,.95,.88),saturate(d.y*.5f+.5f))*.62f;
}
static float3 wood(float3 p,float3 a,float3 b,float w){ float g=fbm(float3(p.x*1.1f,p.y*w,p.z*w)); float l=fbm(float3(p.x*2.3f,p.y*w*3.5f,p.z*w*3.5f)); return mix(a,b,saturate(g*1.25f+.35f*l-.25f)); }
static Mat mat(float id,float3 p,thread float3 &n){
  Mat m={float3(.5),.5,float3(0),.3}; int k=int(id+.5f);
#if NCH>0
  if(k>=20){ int i=(k-20)/4; int w=(k-20)%4; constant Ch &c=CH[i]; float3 q=loc(c,p);
    if(w==0){ m.alb=c.col; float3 a=float3(abs(q.x),q.y,q.z); float bl=exp(-dot(a.xy-float2(.36,.47),a.xy-float2(.36,.47))*95.f)*step(.1f,q.z); m.alb=mix(m.alb,min(c.col*1.25f+float3(.22,.02,.05),float3(.95)),bl*.65f);
      if(c.ears==0){ float ie=smoothstep(.055f,.03f,abs(abs(q.x)-mix(.19f,.235f,saturate((q.y-.95f)/.41f))))*smoothstep(1.02f,1.10f,q.y)*step(.03f,q.z); m.alb=mix(m.alb,float3(.98,.62,.62),ie*.8f);} 
      m.rough=.38; m.coat=.75; }
    else if(w==1){ float3 e=float3(q.x>0?.205f:-.205f,.66,.265); float3 v=normalize(q-e); float3 lk=normalize(c.look); float cc=dot(v,lk);
      m.alb=float3(.93,.92,.90); m.alb=mix(m.alb,float3(.24,.10,.05),smoothstep(.835f,.850f,cc)); m.alb=mix(m.alb,float3(.012,.008,.008),smoothstep(.885f,.905f,cc));
      float3 hl=normalize(lk+float3(-.24,(c.flip>.5f?-.30f:.30f),0)); m.emi=float3(1.7)*smoothstep(.985f,.989f,dot(v,hl)); m.rough=.06; m.coat=1; }
    else if(w==2){ m.alb=float3(.07,.02,.025); m.rough=.3; }
    else { m.alb=float3(1,.8,.4); m.emi=mix(float3(2.8,.85,.06),float3(4.0,2.6,.75),smoothstep(.3f,.95f,n.z)); }
    return m; }
#endif
  if(k==2){ m.alb=mix(float3(.98,.66,.26),float3(.99,.80,.44),saturate(p.y*.5f+.2f)); m.rough=.8; m.coat=.05; }
  return m; }

static float3 onb(float3 n,float2 u,float pw){ float ct=pow(u.x,1.f/(pw+1.f)); float st=sqrt(max(0.f,1-ct*ct)); float ph=2*PI*u.y; float3 a=abs(n.x)>.5f?float3(0,1,0):float3(1,0,0); float3 t=normalize(cross(a,n)),b=cross(n,t); return t*st*cos(ph)+b*st*sin(ph)+n*ct; }
static float3 usph(float2 u){ float z=1-2*u.x; float r=sqrt(max(0.f,1-z*z)); return float3(r*cos(2*PI*u.y),r*sin(2*PI*u.y),z); }
static float3 lightAt(int i,float3 p,thread float3 &ld,thread uint &s,bool vol){ float3 lp=LT[i].pos+LT[i].r*usph(float2(rnd(s),rnd(s))); float3 v=lp-p; float d2=dot(v,v); float d=sqrt(d2); ld=v/d; float3 I=LT[i].I/max(d2,.004f);
  if(LT[i].cone>.5f){ float3 ax=normalize(float3(1,.045,.16)); float c=abs(dot(-ld,ax)); float bm=smoothstep(.9875f,.9985f,c); if(vol) I=LT[i].I*bm*230.f/(d+.35f)*exp(-d*.30f); else I*=.35f; }
  if(max3(I.x,I.y,I.z)<1e-4f) return float3(0);
  if(!vis(p,ld,d-LT[i].r*1.05f)) return float3(0); return I; }

kernel void trace(texture2d<float,access::read_write> acc [[texture(0)]],constant U &u [[buffer(0)]],uint2 g [[thread_position_in_grid]]){
  uint s=g.x*1973u+g.y*9277u+u.frame*26699u+1u; pcg(s); pcg(s);
  float2 px=(float2(g)+float2(rnd(s),rnd(s)))/float(u.size)*2-1; px.y=-px.y;
  float3 f=normalize(CT-CO),rt=normalize(cross(f,float3(0,1,0))),up=cross(rt,f); float3 o=CO,d=normalize(f+(rt*px.x+up*px.y)*FOV);
  float3 L=0,T=1; bool spec=true;
  for(int b=0;b<5;b++){
    float2 h=march(o,d,40); float tm=h.x>0?h.x:9.f;
    if(b==0&&VOL>0){ float hw=3.1f; float t0=length(CO)-hw; float t1=min(tm,length(CO)+hw); if(t1>t0){ float t=mix(t0,t1,rnd(s)); float3 q=o+d*t; for(int i=0;i<NL;i++){ if(i>0) continue; float3 ld; L+=min(VOL*(t1-t0)*lightAt(i,q,ld,s,true)*(1/(4*PI))*(i==1?.5f:1.f),float3(2.2f)); } } }
    if(spec&&b>0){ for(int i=0;i<NL;i++){ float3 oc=o-LT[i].pos; float B=dot(oc,d),C=dot(oc,oc)-LT[i].r*LT[i].r; float D=B*B-C; if(D>0&&-B-sqrt(D)>0&&(-B-sqrt(D))<tm) L+=min(T*LT[i].I/(PI*LT[i].r*LT[i].r),float3(b==1?9.f:1.5f)); } }
    if(h.x<0){ L+=T*sky(d); break; }
    float3 p=o+d*h.x; float3 n=nrm(p); Mat m=mat(h.y,p,n); m.alb=pow(saturate(m.alb),float3(DEEP)); if(dot(n,d)>0) n=normalize(n-1.01f*dot(n,d)*d);
    if(spec||b==0) L+=b==0?m.emi:min(T*m.emi,float3(b==1?4.f:1.f));
    if(max3(m.emi.x,m.emi.y,m.emi.z)>1.4f&&m.rough>.1f) break;
    float ct=saturate(-dot(n,d)); float F=min(.95f,(.04f+.96f*pow(1-ct,5))*m.coat*(m.rough>.5f?.6f:1.f)); float pr=clamp(F,.0f,.95f); if(pr>.001f) pr=max(pr,.12f);
    float3 q=p+n*.0015f;
    if(rnd(s)<pr){ T*=F/pr; float3 r=reflect(d,n); d=onb(r,float2(rnd(s),rnd(s)),2.f/(pow(m.rough,4.f)+1e-4f)); if(dot(d,n)<=0) d=r; spec=true; }
    else { T*=(1-F)/(1-pr)*m.alb; for(int i=0;i<NL;i++){ float3 ld; float3 I=lightAt(i,q,ld,s,false); { float3 k=T*I*max(0.f,dot(n,ld))/PI; L+=b==0?k:min(k,float3(1.6f)); } } d=onb(n,float2(rnd(s),rnd(s)),1); spec=false; }
    o=q; if(b>2){ float pp=max3(T.x,T.y,T.z); if(rnd(s)>pp) break; T/=max(pp,.05f); }
  }
  L=min(L,float3(16)); if(any(isnan(L))) L=0;
  acc.write(acc.read(g)+float4(L,1),g); }
static float3 aces(float3 v){ float3 a=float3(dot(float3(.59719,.35458,.04823),v),dot(float3(.07600,.90834,.01566),v),dot(float3(.02840,.13383,.83777),v)); a=(a*(a+.0245786f)-.000090537f)/(a*(.983729f*a+.4329510f)+.238081f); return saturate(float3(dot(float3(1.60475,-.53108,-.07367),a),dot(float3(-.10208,1.10813,-.00605),a),dot(float3(-.00327,-.07276,1.07602),a))); }
kernel void resolve(texture2d<float,access::read> acc [[texture(0)]],texture2d<float,access::write> out [[texture(1)]],constant U &u [[buffer(0)]],uint2 g [[thread_position_in_grid]]){
  float4 a=acc.read(g); float3 c=a.rgb/max(a.a,1.f)*u.exposure*1.7f; c=aces(c); c=mix(c*12.92f,1.055f*pow(c,float3(1/2.4f))-.055f,step(float3(.0031308),c)); out.write(float4(c,1),g); }
