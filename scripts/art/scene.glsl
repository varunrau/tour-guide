#version 300 es
precision highp float; precision highp int;
out vec4 O; uniform vec2 R; uniform int ST; uniform vec3 C[10];uniform vec3 X[4]; uniform int AA;
#define PI 3.14159265
float bx(vec3 p,vec3 b){vec3 q=abs(p)-b;return length(max(q,0.))+min(max(q.x,max(q.y,q.z)),0.);}
float bx2(vec2 p,vec2 b){vec2 q=abs(p)-b;return length(max(q,0.))+min(max(q.x,q.y),0.);}
float cy(vec3 p,float r,float h){vec2 d=vec2(length(p.xz)-r,abs(p.y)-h);return min(max(d.x,d.y),0.)+length(max(d,0.));}
float arch(vec2 p,float w,float h){return p.y>h?length(p-vec2(0,h))-w:max(abs(p.x)-w,-p.y);} // opening from y=0, springing at h
float tsq(vec3 p,float a,float b,float wa,float wb){float t=clamp((p.y-a)/(b-a),0.,1.),w=mix(wa,wb,t);float k=(wa-wb)/(b-a);return max((max(abs(p.x),abs(p.z))-w)/sqrt(1.+k*k),max(a-p.y,p.y-b));}
float hash(float n){return fract(sin(n)*43758.5453);}
vec2 U(vec2 a,vec2 b){return a.x<b.x?a:b;}
vec2 rot(vec2 p,float a){float c=cos(a),s=sin(a);return vec2(c*p.x-s*p.y,s*p.x+c*p.y);}
vec2 pine(vec3 p,float s){p/=s;float t=cy(p-vec3(0,.55,0),.035,.55);float c=min(length((p-vec3(0,1.2,0))*vec3(1,2.3,1))-.5,min(length((p-vec3(.28,1.05,.1))*vec3(1,2.3,1))-.33,length((p-vec3(-.26,1.08,-.1))*vec3(1,2.3,1))-.34))*.42;return U(vec2(t*s,2.),vec2(c*s,5.));}

vec2 ball(vec3 p,float r){return vec2(length(p*vec3(1,1.1,1))-r,5.);}
float sg2(vec2 p,vec2 a,vec2 b){vec2 u=p-a,v=b-a;return length(u-v*clamp(dot(u,v)/dot(v,v),0.,1.));}
float cypress(vec3 p,float h,float r){float t=clamp(p.y/h,0.,1.);float w=r*sqrt(max(0.,t*(1.-t)*(1.7-t)*2.6))+.01;return max(length(p.xz)-w,max(-p.y,p.y-h))*.6;}
float cren(vec3 p,vec3 b,float n){float d=bx(p,b);vec2 m=mod(p.xz+n*.5,n)-n*.5;vec3 q=abs(p)-b;float in_=max(abs(p.x)-b.x+.07,abs(p.z)-b.z+.07);float teeth=max(max(max(abs(p.x)-b.x,abs(p.z)-b.z),max(-in_,p.y-b.y-.15)),b.y-.01-p.y);float gap=(abs(p.x)-b.x)>(abs(p.z)-b.z)?abs(m.y)-n*.27:abs(m.x)-n*.27;return min(d,max(teeth,gap));}
vec2 palm(vec3 p,float h){p.x-=.12*p.y*p.y/h/h*h*.3;float d=max(length(p.xz)-.055,max(-p.y,p.y-h));vec3 q=p-vec3(0,h,0);float a=atan(q.z,q.x),sg=2.*PI/11.;float k=mod(a+sg*.5,sg)-sg*.5;float rr=length(q.xz);vec2 l=vec2(rr*cos(k),rr*sin(k));float f=.42*l.x-.75*l.x*l.x;float fr=max(max(abs(q.y-f)-.035,abs(l.y)-.1*(1.-l.x/1.05)-.01),l.x-1.);fr=min(fr*.5,length(q)-.1);return U(vec2(d*.8,2.),vec2(fr,5.));}
// materials: 1 stone 2 dark detail 3 ground 4 water 5 leaves 6 accent
vec2 map(vec3 p){
#if SC==0
 vec2 d=vec2(p.y,3.);vec3 q=p;
 float s=bx(q-vec3(0,2.1,0),vec3(.5,2.1,.5));
 vec3 g=q;bool sx=abs(g.x)>abs(g.z);float u=sx?g.z:g.x,o=sx?abs(g.x):abs(g.z);
 float ru=mod(u+.0833,.1667)-.0833; float gr=max(abs(ru)-.042,max(.5-.06-o,max(.35-q.y,abs(mod(q.y-.35,.62)-.29)-.25))); if(abs(u)<.42)s=max(s,-gr);
 s=min(s,min(bx(vec3(abs(q.x),q.y,abs(q.z))-vec3(.5,2.1,.5),vec3(.065,2.1,.065)),bx(q-vec3(0,.16,0),vec3(.6,.16,.6))));
 d=U(d,vec2(s,1.));
 float k=min(bx(q-vec3(0,4.75,0),vec3(.57,.56,.57)),min(bx(q-vec3(0,4.2,0),vec3(.66,.055,.66)),bx(q-vec3(0,5.32,0),vec3(.68,.06,.68))));
 vec2 f=vec2(u,q.y-4.75); float fd=max(length(f)-.45,abs(o-.57)-.035); d=U(d,vec2(k,1.)); d=U(d,vec2(fd,6.));
 float rg=max(abs(length(f)-.455)-.03,abs(o-.57)-.06); d=U(d,vec2(rg,2.));
 float hn=max(min(bx2(rot(f,-.45)-vec2(0,.16),vec2(.022,.17)),bx2(rot(f,1.15)-vec2(0,.11),vec2(.028,.12))),abs(o-.57)-.055); d=U(d,vec2(hn,2.));
 float b=bx(q-vec3(0,5.65,0),vec3(.5,.3,.5)); float bu=mod(u+.125,.25)-.125; if(abs(u)<.49)b=max(b,-max(arch(vec2(bu,q.y-5.42),.08,.3),.36-o)); d=U(d,vec2(b,1.));
 d=U(d,vec2(tsq(q,5.93,6.55,.62,.36),2.)); d=U(d,vec2(tsq(q,6.55,6.8,.32,.32),1.)); d=U(d,vec2(tsq(q,6.78,7.75,.4,.02),2.)); d=U(d,vec2(cy(q-vec3(0,7.9,0),.02,.25),6.));
 vec3 e=vec3(abs(q.x)-.6,q.y-5.65,abs(q.z)-.6); d=U(d,vec2(tsq(e,-.3,.42,.075,.01),1.));
 
#ifdef WIDE
 vec3 w=q-vec3(-7.7,0,-1.6);const float HL=7.;
#else
 vec3 w=q-vec3(-3.6,0,-1.6);const float HL=2.9;
#endif
  float hb=bx(w-vec3(0,.75,0),vec3(HL,.75,.6)); float wu=mod(w.x+.2,.4)-.2; if(abs(w.x)<HL-.05)hb=max(hb,-max(min(arch(vec2(wu,w.y-.25),.1,.25),arch(vec2(wu,w.y-.85),.1,.25)),.5-w.z)); d=U(d,vec2(hb,1.));
 vec3 rf=w-vec3(0,1.5,0); d=U(d,vec2(max((rf.y+abs(rf.z)*.9-.55)*.74,max(-rf.y,abs(rf.x)-HL+.05)),2.));
 vec3 pn=vec3(mod(w.x,.4)-.2,w.y-1.5,w.z-.6); if(abs(w.x)<HL-.1)d=U(d,vec2(tsq(pn,-.1,.42,.05,.005),1.));
 return d;
#elif SC==1
 vec2 d=vec2(p.y,3.);vec3 q=p;q.x*=.86;float r=length(q.xz),a=atan(q.z,q.x);
 float H=mix(1.5,2.32,smoothstep(.02,.0,abs(a-2.35)-1.25)); H=mix(H,1.5+.82*clamp((3.72-abs(a-2.35)*2.4)*2.,0.,1.),0.);
 float n=52.,sg=2.*PI/n,la=(mod(a+sg*.5,sg)-sg*.5)*2.;
 float sh=max(abs(r-2.)-.2,max(-q.y,q.y-H));
 float t=min(floor(q.y/.5),2.),yy=q.y-t*.5;
 float ar=arch(vec2(la,yy-.09),.075,.2); float hole=max(ar,-(r-1.86)); if(q.y<1.5)sh=max(sh,-hole);
 float wn=max(bx2(vec2(la,q.y-1.93),vec2(.035,.055)),1.95-r); if(q.y>1.55&&mod(floor((a+sg*.5)/sg),2.)<.5)sh=max(sh,-wn);
 float cn=1e3; for(int i=1;i<5;i++){float y=i==4?H-.03:float(i)*.5; cn=min(cn,max(abs(r-2.21)-.045,abs(q.y-y)-.035));} if(H<2.&&false)cn=1e3; cn=max(cn,q.y-H);
 float co=max(length(vec2((abs(la)-.121),r-2.2))-.026,max(q.y-1.5,-q.y)); 
 d=U(d,vec2(min(sh,min(cn,co))*.72,1.));
 float in2=max(abs(r-1.5)-.12,max(-q.y,q.y-1.12)); float la2=(mod(a+sg*.5,sg)-sg*.5)*1.5; in2=max(in2,-max(arch(vec2(la2,mod(q.y,.55)-.08),.055,.25),-(r-1.35))); d=U(d,vec2(in2*.72,1.));
 float seat=max((r*.6-q.y+.0)-.0-.55,0.); d=U(d,vec2(max(max(q.y-(.05+max(r-.9,0.)*1.1),r-1.45),-q.y)*.6,2.));
 d=U(d,pine(p-vec3(2.35,0,2.05),1.25)); d=U(d,pine(p-vec3(3.1,0,1.2),1.6)); d=U(d,pine(p-vec3(-2.9,0,1.9),1.05));
 return d;
#elif SC==2
 vec2 d=vec2(p.y,3.);float y=p.y; vec2 q=abs(p.xz);
 float w=1.55*exp(-y*.62)+.075; float t=.27*exp(-y*.42)+.035; float c=w-t;
 float lg=max(max(abs(q.x-c),abs(q.y-c))-t,max(-y,y-2.55)); float up=max(max(q.x,q.y)-w,max(2.5-y,y-6.6));
 float s=min(lg,up)*.62;
 float o=max(q.x,q.y),u=q.x>q.y?p.z:p.x; float uc=y<2.55?(abs(u)-c)/t:u/w; 
 float cell=y<2.55?t*2.:w*2.; float v=y<2.55?y/(.62*exp(-y*.36)):log(max(y,.1))*7.; float fv=fract(v)*2.-1.; float X=min(abs(uc-fv),abs(uc+fv)); float m=(X>.36&&abs(uc)<.66)?2.:1.;
 d=U(d,vec2(s,m));
 d=U(d,vec2(min(bx(p-vec3(0,1.02,0),vec3(.95,.085,.95)),min(bx(p-vec3(0,1.13,0),vec3(1.,.022,1.)),min(bx(p-vec3(0,2.5,0),vec3(.47,.07,.47)),bx(p-vec3(0,2.6,0),vec3(.5,.02,.5))))),1.));
 d=U(d,vec2(min(bx(p-vec3(0,6.62,0),vec3(.15,.07,.15)),min(cy(p-vec3(0,6.8,0),.07,.14),cy(p-vec3(0,7.2,0),.018,.4))),1.));
 vec2 h=vec2(u,y-.02); float R1=.9; float ac=max(abs(length(h*vec2(1.,1.02))-R1)-.05,abs(o-(1.18-y*.32))-.04); ac=max(ac,.1-y); d=U(d,vec2(ac*.7,1.));
 vec3 f=vec3(q.x-1.28,p.y,q.y-1.28); d=U(d,vec2(tsq(f,0.,.16,.42,.36),1.));
 vec3 tr=p; float row=1e3; for(int i=0;i<5;i++){float fi=float(i);vec3 c1=vec3(2.35,.36,3.1-fi*1.15);float rr=.36+.05*hash(fi);row=min(row,min(length(tr-c1)-rr,length(vec3(tr.x+2.35,tr.y-.36,tr.z-3.1+fi*1.15))-rr));} d=U(d,vec2(row,5.));
 return d;
#elif SC==3
 float z=p.z; float sx=.55*sin(z*.33+.2)-.1; vec3 q=p; q.x-=sx*(1.-smoothstep(3.,5.,z)); float gy=max(0.,-(z-1.))*.13; float st=floor(max(0.,-(z-1.))/.45)*.45*.13; 
 vec2 d=vec2(min(q.y-gy*step(1.2,abs(q.x))+.0, 1e3),3.); d.x=abs(q.x)<1.15?q.y-st:q.y-gy-.25*smoothstep(1.15,2.6,abs(q.x)); d.x*=.75;
 float sp=.95; float id=clamp(floor((z+.475)/sp),-13.,2.); for(int k=-1;k<=1;k++){float j=clamp(id+float(k),-13.,2.);float zc=j*sp; vec3 g=p; float s2=(.55*sin(zc*.33+.2)-.1)*(1.-smoothstep(3.,5.,zc)); g.x-=s2; g.z-=zc; g.y-=floor(max(0.,-(zc-1.))/.45)*.45*.13;
  float ax=abs(g.x); float lx=ax-.98-(1.6-g.y)*.05; float leg=max(length(vec2(lx,g.z))-.105,max(-g.y,g.y-2.2)); d=U(d,vec2(leg,1.));
  d=U(d,vec2(max(length(vec2(lx,g.z))-.135,max(-g.y,g.y-.34)),2.));
  d=U(d,vec2(bx(g-vec3(0,1.82,0),vec3(1.22,.075,.055)),1.)); d=U(d,vec2(bx(g-vec3(0,2.0,0),vec3(.09,.15,.05)),2.));
  float cv=.05*ax*ax; d=U(d,vec2(bx(g-vec3(0,2.2+cv,0),vec3(1.36,.075,.1))*.9,1.)); d=U(d,vec2(bx(g-vec3(0,2.325+cv,0),vec3(1.5,.05,.16))*.9,2.)); }
 vec3 e=p-vec3(-.36,.62,-5.2); d=U(d,vec2(max(length(e.xz)-.16+.06*(e.y),abs(e.y-.38)-.42),2.)); vec3 um=e-vec3(0,1.0,0); d=U(d,vec2(max((length(um.xz)+um.y*1.9-.4)*.46,-um.y),6.));
 for(int i=0;i<7;i++){float fi=float(i);float sd=i%2==0?1.:-1.;vec3 t=p-vec3(sd*(2.7+hash(fi)*1.1),0,1.2-fi*2.);float tk=max(length(t.xz)-.17,-t.y); d=U(d,vec2(tk,5.));}
 return d;
#elif SC==4
 vec2 d=vec2(p.y,3.); 
 #define ON(P,S) onion((P)/(S))*(S)
 vec3 q=p; float bd=bx(q-vec3(0,.62,0),vec3(3.1,.62,.7)); float u=mod(q.x+.2,.4)-.2; if(abs(q.x)<3.)bd=max(bd,-max(arch(vec2(u,q.y-.14),.12,.5),.52-q.z)); bd=min(bd,min(bx(q-vec3(0,1.27,0),vec3(3.18,.05,.78)),bx(q-vec3(0,.04,0),vec3(3.2,.05,.95)))); 
 d=U(d,vec2(bd,1.)); vec3 cr=vec3(mod(q.x+.1,.2)-.1,q.y-1.38,q.z-.74); if(abs(q.x)<3.15)d=U(d,vec2(tsq(cr,-.08,.11,.055,.01),1.));
 float a=atan(q.z,q.x),r=length(q.xz); float dr=max(abs(r-.0)-.92,abs(q.y-1.72)-.42); float n=16.,sg=2.*PI/n,la=(mod(a+sg*.5,sg)-sg*.5)*.92; dr=max(dr,-max(arch(vec2(la,q.y-1.5),.09,.3),.8-r)); dr=min(dr,min(cy(q-vec3(0,2.15,0),1.,.045),cy(q-vec3(0,1.33,0),1.,.05))); d=U(d,vec2(dr,1.));
 float A=1e3; for(int i=0;i<4;i++){vec3 c;float s;if(i==0){c=vec3(0,2.18,0);s=1.;}else if(i==1){c=vec3(-1.85,1.72,0);s=.56;}else if(i==2){c=vec3(1.85,1.72,0);s=.56;}else{c=vec3(0,-9,0);s=.1;} vec3 o=(p-c)/s; float y=o.y,rr=length(o.xz); float yy=clamp(y,0.,2.6);
  float pr=yy<.62?1.02*sqrt(max(0.,1.-pow((yy-.5)/ .98,2.)))+.02*0.:yy<1.9?mix(1.013,.07,pow(smoothstep(.45,1.72,yy),.8)):.05*(2.75-yy)/.85+.012; pr=yy<.62?pr*mix(.92,1.,smoothstep(0.,.4,yy)):pr; float fl=1.+.018*cos(atan(o.z,o.x)*24.)*step(y,1.4);
  float dd=max((rr-pr*fl)*.42,max(-y,y-2.6))*s; A=min(A,dd); if(i>0&&i<3){vec3 b=p-vec3(c.x,1.5,0);A=min(A,cy(b,.5,.22));}}
 d=U(d,vec2(A,1.));
 for(int i=0;i<4;i++){float xs=i==0?-1.12:i==1?1.12:i==2?-2.85:2.85; vec3 m=p-vec3(xs,0,.55); float ms=min(cy(m-vec3(0,1.5,0),.085,1.45),min(cy(m-vec3(0,2.95,0),.17,.035),cy(m-vec3(0,2.1,0),.13,.03))); ms=min(ms,max(length(m.xz)-.12*sqrt(max(0.,1.-pow((clamp(m.y,2.98,3.5)-3.12)/.38,2.))),max(2.98-m.y,m.y-3.5))*.5); ms=min(ms,cy(m-vec3(0,3.55,0),.014,.2)); d=U(d,vec2(ms,1.));}
 for(int i=0;i<6;i++){float fi=float(i);float x=(fi-2.5)*1.25;vec3 t=p-vec3(x+.1*hash(fi),.2,2.1+.25*hash(fi+3.));d=U(d,vec2(length(t*vec3(1,1.15,1))-.33-.1*hash(fi+7.),5.));}
 return d;
#elif SC==6
 vec2 d=vec2(p.y,3.);vec3 q=p;float g=1e3;
 float e=bx(q-vec3(0,.45,0),vec3(1.25,.45,.8));e=min(e,bx(q-vec3(0,1.,0),vec3(.98,.35,.66)));e=min(e,bx(q-vec3(0,2.,0),vec3(.8,1.5,.52)));e=min(e,bx(q-vec3(0,2.5,0),vec3(.6,2.45,.6)));e=min(e,bx(q-vec3(0,2.7,0),vec3(.7,1.95,.44)));e=min(e,bx(q-vec3(0,5.1,0),vec3(.48,.22,.46)));e=min(e,bx(q-vec3(0,5.35,0),vec3(.38,.2,.36)));
 bool sx=abs(q.x)>abs(q.z)*1.2;float u=sx?q.z:q.x;float m=mod(u+.075,.15)-.075;if(q.y>1.35&&q.y<4.9)e=max(e,-max(abs(m)-.036,-(e+.05)));
 d=U(d,vec2(e*.85,1.));
 float ms=min(cy(q-vec3(0,5.8,0),.2,.32),cy(q-vec3(0,6.15,0),.155,.14));float fa=atan(q.z,q.x);ms=min(ms,max(max(min(abs(q.x),abs(q.z))-.035,max(abs(q.x),abs(q.z))-.27+.12*(q.y-5.5)),abs(q.y-5.8)-.33));d=U(d,vec2(ms*.8,1.));d=U(d,vec2(max((length(q.xz)-.16+(q.y-6.28)*.55)*.8,max(6.28-q.y,q.y-6.52)),2.));d=U(d,vec2(cy(q-vec3(0,7.0,0),.022,.55),2.));
 for(int i=0;i<11;i++){float fi=float(i);float x=i<5?-2.9+fi*.72-.2*hash(fi):i<8?1.65+(fi-5.)*.95:-2.4+(fi-8.)*2.5;float z=i<8?-1.9-1.1*hash(fi+4.):1.35;float h=i<8?1.5+1.75*hash(fi+11.):.42+.4*hash(fi+3.);if(i==9){x=-.35;h=.32;}vec3 c=p-vec3(x,h,z);vec3 b=vec3(.36+.1*hash(fi+7.),h,.42);float k=bx(c,b);float mt_=1.;vec3 w=abs(c)-b;if(c.y<h-.12){float uu=w.x>w.z?c.z:c.x;vec2 wc=vec2(mod(uu+.07,.14)-.07,mod(c.y,.2)-.1);if(abs(wc.x)<.036&&abs(wc.y)<.058)mt_=2.;}d=U(d,vec2(k,mt_));if(i==1||i==6){vec3 t=c-vec3(0,h,0);d=U(d,vec2(min(cy(t-vec3(0,.3,0),.17,.15),cy(t-vec3(0,.08,0),.02,.1)),2.));d=U(d,vec2(max((length(t.xz)+(t.y-.45)*1.1-.2)*.65,.45-t.y),2.));}else if(i==3||i==7){d=U(d,vec2(bx(c-vec3(0,h+.14,0),vec3(b.x*.6,.16,b.z*.6)),1.));}}
 return d;
#elif SC==7
 float hx=1.15*exp(-pow((p.z+.4)/1.9,2.))*smoothstep(7.,3.,abs(p.x+.2));vec2 d=vec2((p.y-hx)*.72,3.);vec3 q=p-vec3(0,1.02,0);
 float a=cren(q-vec3(-.1,1.0,0),vec3(.62,1.2,.62),.25);{vec3 w=q-vec3(-.1,0,0);float u=abs(w.x)>abs(w.z)?w.z:w.x;float m=mod(u+.17,.34)-.17;if(abs(u)<.5)a=max(a,-max(min(arch(vec2(m,w.y-.95),.075,.2),arch(vec2(m,w.y-1.6),.045,.08)),-(a+.12)));}
 float b=cren(q-vec3(-2.7,.75,.1),vec3(.42,.95,.42),.2);b=min(b,cren(q-vec3(1.75,.6,.1),vec3(.36,.78,.4),.2));b=min(b,cren(q-vec3(3.35,.5,-.2),vec3(.33,.8,.35),.2));{vec3 w=q-vec3(1.75,0,.1);b=max(b,-max(arch(vec2(w.x,w.y-.75),.07,.18),.3-w.z));w=q-vec3(-2.7,0,.1);b=max(b,-max(arch(vec2(w.x,w.y-1.),.07,.18),.3-w.z));}
 float c=cren(q-vec3(0,.2,0),vec3(4.9,.42,.2),.22);c=min(c,bx(q-vec3(-1.35,.5,-.35),vec3(.7,.5,.4)));c=min(c,bx(q-vec3(.95,.45,-.3),vec3(.5,.55,.42)));{float m=mod(q.x+.13,.26)-.13;if(q.y>.62)c=max(c,-max(arch(vec2(m,q.y-.68),.05,.14),-q.z-.02));}
 d=U(d,vec2(min(a,min(b,c)),1.));vec3 r1=q-vec3(-1.35,1.,-.35),r2=q-vec3(.95,1.,-.3);d=U(d,vec2(max(max(abs(r1.x)-.78+r1.y*.9,abs(r1.z)-.48+r1.y*1.2)*.6,-r1.y),2.));d=U(d,vec2(max(max(abs(r2.x)-.58+r2.y*.9,abs(r2.z)-.5+r2.y*1.2)*.6,-r2.y),2.));
 float tr=1e3;for(int i=0;i<15;i++){float fi=float(i);vec3 t=p-vec3(-5.3+fi*.76+.3*hash(fi),.35+.25*hash(fi+5.),1.75+.7*hash(fi+2.));tr=min(tr,length(t*vec3(1,1.05,1))-.4-.14*hash(fi+9.));}
 for(int i=0;i<9;i++){float fi=float(i);tr=min(tr,cypress(p-vec3(-4.7+fi*1.15+.35*hash(fi+20.),.7,1.05+.2*hash(fi)),1.15+.55*hash(fi+31.),.2));}d=U(d,vec2(tr,5.));
 float mx=p.x+.4;float rg=4.9+2.*(1.-abs(fract(mx*.115+.42)*2.-1.))+1.*(1.-abs(fract(mx*.31+.1)*2.-1.))+.25*(1.-abs(fract(mx*.83)*2.-1.));float mz=(p.y-(rg-abs(p.z+13.)*(1.15+.25*sin(mx*1.9))))*.42;d=U(d,vec2(max(mz,p.z+4.5),7.));
 return d;
#elif SC==8
 vec2 d=vec2(p.y,3.);vec3 q=p;float s=bx(q-vec3(0,1.3,-1.7),vec3(1.6,1.3,2.1));
 s=min(s,bx(q-vec3(0,1.62,0),vec3(1.05,1.62,.45)));for(int i=0;i<3;i++){float x=(float(i)-1.)*.68;float w=i==1?.24:.2;s=max(s,-max(arch(vec2(q.x-x,q.y),w,i==1?.95:.8),.22-q.z));s=max(s,-max(arch(vec2(q.x-x,q.y-1.75),w*.8,.75),.3-q.z));s=min(s,cy(q-vec3(x-.34,.75,.47),.055,.75));s=min(s,cy(q-vec3(x-.34,2.25,.47),.05,.6));}s=min(s,min(cy(q-vec3(1.02,.75,.47),.055,.75),cy(q-vec3(1.02,2.25,.47),.05,.6)));
 s=min(s,min(bx(q-vec3(0,1.58,0),vec3(1.98,.06,.62)),bx(q-vec3(0,2.96,0),vec3(1.9,.06,.6))));
 vec3 t=q-vec3(-1.45,0,0);float T=bx(t-vec3(0,2.2,0),vec3(.46,2.2,.46));for(int i=0;i<3;i++){float y=i==0?.35:i==1?1.85:3.22;float u=abs(t.x)>abs(t.z)?t.z:t.x;T=max(T,-max(arch(vec2(u,t.y-y),.17,i==0?.7:.62),.33-max(abs(t.x),abs(t.z))));}
 T=min(T,bx(t-vec3(0,4.42,0),vec3(.55,.06,.55)));T=min(T,min(cy(t-vec3(0,1.5,0),0.,0.),bx(vec3(abs(t.x)-.42,t.y-2.2,abs(t.z)-.42),vec3(.075,2.2,.075))));float o=max(max(abs(t.x),abs(t.z)),(abs(t.x)+abs(t.z))*.707)-.36;float O2=max(o,abs(t.y-4.86)-.42);{float a=atan(t.z,t.x),sg=PI/4.;float k=(mod(a+sg*.5,sg)-sg*.5)*.36;O2=max(O2,-max(arch(vec2(k,t.y-4.6),.075,.36),.24-length(t.xz)));}T=min(T,O2);T=min(T,cy(t-vec3(0,5.3,0),.42,.045));
 d=U(d,vec2(min(s,T)*.9,1.));d=U(d,vec2(max(length((t-vec3(0,5.33,0))*vec3(1,.85,1))-.34,5.33-t.y)*.85,2.));d=U(d,vec2(min(cy(t-vec3(0,5.82,0),.09,.16),cy(t-vec3(0,6.15,0),.02,.2)),1.));
 vec3 v=q-vec3(1.45,0,0);float S=bx(v-vec3(0,1.62,0),vec3(.46,1.62,.46));S=min(S,bx(vec3(abs(v.x)-.42,v.y-1.62,abs(v.z)-.42),vec3(.075,1.62,.075)));{float u=abs(v.x)>abs(v.z)?v.z:v.x;S=max(S,-max(min(arch(vec2(u,v.y-.35),.17,.7),arch(vec2(u,v.y-1.85),.17,.62)),.33-max(abs(v.x),abs(v.z))));}S=min(S,bx(vec3(abs(v.x)-.3,v.y-3.42,abs(v.z)-.3),vec3(.1,.22,.1)));d=U(d,vec2(S*.9,1.));
 vec3 pd=q-vec3(0,3.02,0);d=U(d,vec2(max((pd.y+abs(pd.x)*.42-.42)*.9,max(-pd.y,abs(pd.z-.1)-.42)),1.));
 d=U(d,palm(p-vec3(2.35,0,1.6),2.1));d=U(d,palm(p-vec3(-2.6,0,1.7),1.65));d=U(d,palm(p-vec3(3.05,0,2.3),1.35));
 for(int i=0;i<7;i++){float fi=float(i);d=U(d,ball(p-vec3(-3.2+fi*1.07,.08,1.9+.25*hash(fi)),.24+.07*hash(fi+3.)));}
 return d;
#elif SC==9
 vec2 d=vec2(p.y,3.);float S=1.7;vec3 q=p;if(p.z>2.6)return U(d,vec2(p.z-2.45+.02,3.)).x<p.y?vec2(max(.05,p.z-2.6+.1),3.):d;
 float iz=clamp(floor(q.z/S+.5),-9.,1.);float z=q.z-iz*S;float ix=clamp(floor(q.x/S+.5),-7.,7.);float x=q.x-ix*S;float xa=mod(q.x,S)-S*.5;
 float col=max(length(vec2(x,z))-.105,q.y-1.5);d=U(d,vec2(col,1.));d=U(d,vec2(min(cy(vec3(x,q.y-.06,z),.16,.06),bx(vec3(x,q.y-1.6,z),vec3(.15+.05*(q.y-1.6)*4.,.12,.15+.05*(q.y-1.6)*4.))*.8),6.));
 vec2 a=vec2(xa,q.y-2.02);float R1=.66;float ra=length(a);float ar=max(max(abs(ra-R1)-.125,abs(z)-.12),-.34-a.y);float an=atan(a.y,a.x);float v=fract((an+PI)/PI*8.5);d=U(d,vec2(ar,v<.5?8.:1.));
 float pier=bx(vec3(x,q.y-2.5,z),vec3(.15,.8,.12));d=U(d,vec2(pier,1.));
 vec2 b=vec2(xa,q.y-3.12);float br=max(max(abs(length(b)-.72)-.15,abs(z)-.15),-b.y-.02);float bn=atan(b.y,b.x);d=U(d,vec2(br,fract((bn+PI)/PI*9.5)<.5?8.:1.));
 float wl=max(max(.86-length(b),abs(z)-.13),max(-b.y,q.y-4.3));d=U(d,vec2(wl,1.));
 return d;
#elif SC==10
 vec2 d=vec2(p.y,4.);vec3 q=p;float s=bx(q-vec3(0,2.55,0),vec3(2.6,2.55,.45));s=max(s,-max(arch(vec2(q.x,q.y-1.25),.58,2.),-1.));s=max(s,-arch(vec2(q.x,q.y),.42,.55));s=max(s,-arch(vec2(abs(q.x)-1.42,q.y-2.7),.3,1.35));s=max(s,-max(arch(vec2(q.x,q.y-4.13),.13,.24),.25-q.z));
 float pr=bx(vec3(abs(q.x)-.86,q.y-2.4,q.z),vec3(.2,2.4,.62));pr=min(pr,bx(vec3(abs(q.x)-1.92,q.y-2.4,q.z),vec3(.16,2.4,.58)));s=min(s,pr);s=min(s,bx(q-vec3(0,1.05,0),vec3(1.05,.07,.66)));s=min(s,bx(q-vec3(0,4.8,0),vec3(2.8,.07,.68)));s=min(s,bx(vec3(q.x,q.y-5.12,abs(q.z)-.45),vec3(2.8,.16,.06)));
 float bl=mod(q.x+.2,.4)-.2;s=min(s,bx(vec3(bl,q.y-5.12,q.z-.5),vec3(.05,.24,.05)));d=U(d,vec2(s,1.));
 float ax=abs(q.x);float sd=q.x>0.?1.3:0.;float bz=floor(q.z*1.6+sin(q.y*.8+sd)*.8);float strat=floor(q.y*2.2+sin(q.z*.9+sd*2.)*.6);float op=1.95+.42*max(q.z-.4,0.)+.3*sin(q.y*.95+sd)+.22*hash(bz+sd*7.)+.2*hash(strat+3.+sd*5.)-.12*(q.y-2.5)*.3;if(q.z<-.5)op=1.6+.25*hash(strat+sd);float top=4.95-.3*max(q.z-1.,0.)+.12*hash(bz);float cl=max((op-ax)*.45,(q.y-top)*.6);d=U(d,vec2(cl,7.));
 for(int i=0;i<4;i++){float fi=float(i);float sg=i<2?-1.:1.;vec3 h=p-vec3(sg*(2.75+mod(fi,2.)*.75),5.05,-.5-.6*mod(fi,2.));float H=.34+.18*hash(fi+2.);d=U(d,vec2(bx(h-vec3(0,H,0),vec3(.36,H,.35)),6.));vec3 rf=h-vec3(0,H*2.,0);d=U(d,vec2(max((rf.y+abs(rf.z)*.6-.22)*.85,max(-rf.y,abs(rf.x)-.4)),2.));vec2 ww=vec2(abs(h.x)-.15,h.y-H*1.1);d=U(d,vec2(max(bx2(ww,vec2(.045,.08)),abs(h.z-.35)-.01),2.));}
 for(int i=0;i<10;i++){float fi=float(i);float sg=mod(fi,2.)<.5?-1.:1.;d=U(d,ball(p-vec3(sg*(1.75+.42*fi*.22+.3*hash(fi)),.12+.2*hash(fi+1.),.9+fi*.24),.26+.16*hash(fi+6.)));}
 return d;
#elif SC==11
 vec2 d=vec2(p.y,3.);vec3 q=p;float s=bx(q-vec3(0,2.15,0),vec3(.68,2.15,.68));bool sx=abs(q.x)>abs(q.z);float u=sx?q.z:q.x,o=max(abs(q.x),abs(q.z));
 float pn=bx2(vec2(abs(u)-.4,q.y-2.75),vec2(.15,1.2));vec2 dg=vec2(abs(u)-.4,q.y)*vec2(1.,.72);float w1=abs(fract((dg.x+dg.y)*5.)-.5),w2=abs(fract((dg.x-dg.y)*5.)-.5);float lat=.3-max(w1,w2);s=max(s,-max(max(pn,lat*.14),.64-o));
 s=max(s,-max(bx2(vec2(u,q.y-2.75),vec2(.17,1.25)),.655-o));for(int i=0;i<4;i++){float y=.75+float(i)*.85;s=max(s,-max(arch(vec2(abs(u)-.065,q.y-y),.045,.24),.5-o));}
 s=min(s,bx(q-vec3(0,4.33,0),vec3(.74,.05,.74)));float b=bx(q-vec3(0,4.85,0),vec3(.64,.5,.64));float bu=mod(u+.115,.23)-.115;if(abs(u)<.57)b=max(b,-max(arch(vec2(bu,q.y-4.52),abs(u)<.115?.085:.07,.42),.44-o));b=min(b,bx(q-vec3(0,4.8,0),vec3(.34,.5,.34)));s=min(s,b);s=min(s,bx(q-vec3(0,5.38,0),vec3(.73,.045,.73)));
 {float pu=mod(u+.12,.24)-.12;if(abs(u)<.72)s=min(s,bx(vec3(pu,q.y-5.5,o-.66),vec3(.025,.12,.025)));vec3 cn=vec3(abs(q.x)-.63,q.y-5.42,abs(q.z)-.63);s=min(s,tsq(cn,0.,.45,.07,.012));}
 float c=bx(q-vec3(0,5.75,0),vec3(.4,.36,.4));c=max(c,-max(arch(vec2(abs(u)-.18,q.y-5.52),.075,.28),.28-o));c=min(c,bx(q-vec3(0,6.12,0),vec3(.46,.035,.46)));float r=length(q.xz);c=min(c,cy(q-vec3(0,6.38,0),.27,.24));{float a=atan(q.z,q.x),sg=PI/4.;float k=(mod(a+sg*.5,sg)-sg*.5)*.27;c=max(c,-max(arch(vec2(k,q.y-6.22),.05,.22),.18-r));}c=min(c,cy(q-vec3(0,6.64,0),.32,.03));c=min(c,cy(q-vec3(0,6.8,0),.17,.15));s=min(s,c);d=U(d,vec2(s*.85,1.));
 d=U(d,vec2(max(length((q-vec3(0,6.94,0))*vec3(1,.9,1))-.19,6.94-q.y),2.));d=U(d,vec2(min(cy(q-vec3(0,7.25,0),.018,.14),min(length((q-vec3(0,7.5,0))*vec3(1.5,.62,1.5))-.1,bx(q-vec3(.09,7.52,0),vec3(.07,.09,.012)))),6.));
 vec3 v=q-vec3(-3.9,0,-1.5);float k=bx(v-vec3(0,.72,0),vec3(3.,.72,.9));k=min(k,bx(v-vec3(-.1,1.1,-.35),vec3(2.7,1.1,.55)));float m=mod(v.x+.35,.7)-.35;if(abs(v.x)<2.9){k=max(k,-max(arch(vec2(m,v.y-.3),.13,.5),.76-v.z));k=max(k,-max(arch(vec2(m,v.y-1.58),.09,.25),.1-v.z));}
 float m2=mod(v.x,.7)-.35;if(abs(v.x)<3.05){vec3 bt=vec3(m2,v.y,v.z-.95);k=min(k,bx(bt-vec3(0,.8,0),vec3(.075,.8,.1)));k=min(k,tsq(bt-vec3(0,1.6,0),0.,.5,.085,.01));vec3 b2=vec3(m2,v.y,v.z-.2);k=min(k,tsq(b2-vec3(0,2.15,0),0.,.5,.075,.01));float fl=abs((v.y-1.45)-(.95-v.z)*.75)-.05;k=min(k,max(max(fl*.8,abs(m2)-.04),max(v.z-.95,.2-v.z)));}
 d=U(d,vec2(k*.9,1.));
 for(int i=0;i<9;i++){float fi=float(i);vec3 t=p-vec3(-4.4+fi*.95,.62,1.75+.3*hash(fi));d=U(d,vec2(max(length(t.xz)-.04,abs(t.y+.35)-.35),2.));d=U(d,ball(t,.36+.05*hash(fi+2.)));vec3 f=t;float n1=length(f-.33*normalize(vec3(.4,.3,1.)))-.055,n2=length(f-.33*normalize(vec3(-.5,.05,1.)))-.055,n3=length(f-.34*normalize(vec3(.05,-.45,1.)))-.055,n4=length(f-.34*normalize(vec3(-.1,.75,1.)))-.055;d=U(d,vec2(min(min(n1,n2),min(n3,n4)),8.));}
 return d;
#elif SC==12
 vec2 d=vec2(p.y,3.);{float st=min(abs(p.x*.35+p.z+1.5),min(abs(p.z*.3-p.x-1.55),abs(p.z*.42-p.x+2.7)));st=min(st,abs(p.x*.35+p.z-2.));if(st<.13)d.y=7.;vec2 g=p.xz;float w=min(sg2(g,vec2(0,0),vec2(-.75,1.05)),sg2(g,vec2(-.75,1.05),vec2(-3.2,1.75)));if(w<.13)d.y=8.;}
 vec3 q=p;vec3 c=q-vec3(0,2.35,0);float h=clamp(q.y/2.35,0.,1.);float R0=.05,R1=.98;float cone=(length(q.xz)-mix(R0,.86,pow(h,.92)))*.8;float body=min(max(cone,max(-q.y+.02,q.y-1.95)),length(c)-R1);d=U(d,vec2(body,1.));
 float hole=max(length(c.xy-vec2(.0,.0))-.42,abs(c.z-.9)-.16);d=U(d,vec2(hole,6.));
 vec3 e=c;float band=max(length(vec2(length(e.xy)-1.2,e.z))-.105,-e.y);d=U(d,vec2(band,8.));vec3 k=vec3(abs(e.x)-1.12,e.y+.05,e.z);float cup=max(length(k.yz)-.43,abs(k.x)-.17)-.05;d=U(d,vec2(cup,8.));float pad=max(length(k.yz)-.36,abs(k.x+.2)-.1)-.03;d=U(d,vec2(pad,2.));
 return d;
#elif SC==13
 vec2 d=vec2(p.y,3.);float h=.36*abs(fract(p.x/1.7)-.5)*2.+.05;float m=max(abs(p.y-h)-.035,max(abs(p.x)-1.7,abs(p.z)-1.22))*.85;float mt_=1.;vec2 g=p.xz;
 float st=min(abs(g.y*.9+g.x*.35-.55),min(abs(g.x*.95-g.y*.25+.55),min(abs(g.x-g.y*.3-1.12),abs(g.y+.62-g.x*.12))));if(st<.045)mt_=7.;
 float w=min(min(sg2(g,vec2(-1.35,.82),vec2(-.72,.42)),sg2(g,vec2(-.72,.42),vec2(-.1,.78))),min(sg2(g,vec2(-.1,.78),vec2(.52,.35)),sg2(g,vec2(.52,.35),vec2(1.3,.72))));if(w<.085)mt_=2.;float so=min(length(g-vec2(-1.35,.82)),length(g-vec2(1.3,.72)));if(so<.17)mt_=2.;if(so<.085)mt_=6.;d=U(d,vec2(m,mt_));
 vec3 t=p-vec3(-.78,.1,-.35);float s=bx(t-vec3(0,.85,0),vec3(.25,.85,.25));s=min(s,min(bx(t-vec3(0,1.62,0),vec3(.31,.24,.31)),bx(vec3(abs(t.x)-.25,t.y-.85,abs(t.z)-.25),vec3(.035,.85,.035))));d=U(d,vec2(s,1.));d=U(d,vec2(tsq(t,1.86,2.55,.33,.01),2.));float u=abs(t.x)>abs(t.z)?t.z:t.x,o=max(abs(t.x),abs(t.z));d=U(d,vec2(max(length(vec2(u,t.y-1.62))-.17,abs(o-.31)-.02),6.));d=U(d,vec2(max(min(sg2(vec2(u,t.y-1.62),vec2(0),vec2(0,.12)),sg2(vec2(u,t.y-1.62),vec2(0),vec2(.08,-.03)))-.018,abs(o-.32)-.03),2.));
 vec3 v=p-vec3(.72,.12,-.38);float b=bx(v-vec3(0,.38,0),vec3(.62,.38,.36));float mm=mod(v.x+.155,.31)-.155;b=max(b,-max(arch(vec2(mm,v.y-.12),.085,.26),.26-v.z));b=min(b,bx(v-vec3(0,.78,0),vec3(.68,.04,.42)));b=min(b,cy(v-vec3(0,.92,0),.34,.13));d=U(d,vec2(b,1.));d=U(d,vec2(max(length(v-vec3(0,1.03,0))-.36,1.03-v.y),2.));d=U(d,vec2(cy(v-vec3(0,1.48,0),.03,.13),2.));
 return d;
#elif SC==14
 vec2 d=vec2(p.y,3.);vec3 q=p-vec3(0,0,0);q.xz=rot(q.xz,-.42);q.yz=rot(q.yz,.0);q.z+=q.y*.16;q.y-=1.66;vec2 f=q.xy;
 float t2=bx2(f,vec2(1.08,1.62)-.2)-.2;t2=max(t2,-(length(vec2(abs(f.x)-1.1,f.y+.62))-.19));float b=max(t2,abs(q.z)-.055)*.95;float mt_=1.;
 if(q.z>.03){float st=min(abs(f.x*.4+f.y-.62),min(abs(f.x-f.y*.35+.62),min(abs(f.x-f.y*.22-.2),abs(f.y*.9-f.x*.3-1.18))));if(f.y>-.5&&st<.035)mt_=7.;float w=min(sg2(f,vec2(-.62,-.12),vec2(-.42,.42)),min(sg2(f,vec2(-.42,.42),vec2(.18,.46)),sg2(f,vec2(.18,.46),vec2(.55,1.1))));if(w<.085)mt_=2.;float so=min(length(f-vec2(-.62,-.12)),length(f-vec2(.55,1.1)));if(so<.2)mt_=2.;if(so<.105)mt_=1.;if(length(f-vec2(.02,.45))<.245)mt_=2.;if(length(f-vec2(.02,.45))<.165)mt_=6.;
  if(abs(f.y+.62)<.03&&abs(f.x)<.86&&length(vec2(mod(f.x+.06,.12)-.06,f.y+.62))<.03)mt_=2.;vec2 pb=f-vec2(.56,-1.12);if(length(pb)<.29)mt_=2.;if(max(-pb.x-.08,abs(pb.y)*.86+pb.x*.5-.075)<0.)mt_=1.;if(bx2(f-vec2(-.42,-1.02),vec2(.36,.055))<0.||bx2(f-vec2(-.52,-1.24),vec2(.26,.04))<0.)mt_=2.;}
 d=U(d,vec2(b,mt_));return d;
#elif SC==15
 vec2 d=vec2(p.y,3.);{float cx=.75*sin(p.z*.62)*smoothstep(.3,3.,abs(p.z))*(p.z>0.?1.:0.);if(abs(p.x-cx)<.46+.05*max(p.z,0.))d.y=7.;}
 vec3 q=p;float s=bx(q-vec3(0,1.75,0),vec3(1.7,1.75,.62));s=max(s,-arch(vec2(q.x,q.y),.62,1.55));s=min(s,min(bx(q-vec3(0,2.62,0),vec3(1.84,.075,.76)),bx(q-vec3(0,3.5,0),vec3(1.84,.09,.76))));s=min(s,bx(q-vec3(0,3.7,0),vec3(1.5,.14,.5)));s=min(s,bx(vec3(abs(q.x)-1.16,q.y-.18,q.z),vec3(.56,.18,.74)));s=min(s,min(cy(vec3(abs(q.x)-.84,q.y-1.38,q.z-.68),.1,1.22),cy(vec3(abs(q.x)-1.5,q.y-1.38,q.z-.68),.1,1.22)));{float rr=length(q.xy-vec2(0,1.55));s=min(s,max(max(abs(rr-.7)-.07,1.55-q.y),abs(q.z)-.68));}s=max(s,-max(bx2(vec2(q.x,q.y-3.06),vec2(1.25,.2)),.57-q.z));d=U(d,vec2(s*.9,1.));
 return d;
#else
 vec2 d=vec2(p.y+.02*sin(p.x*3.+p.z*1.3)*0.,4.);
 for(int i=0;i<2;i++){float zc=i==0?0.:-11.;vec3 q=p-vec3(0,0,zc);float y=q.y;float w=y<1.6?.24:y<2.75?.205:y<3.75?.17:.135; float lx=abs(q.x)-.62; float lg=max(max(abs(lx)-w*.72,abs(q.z)-w),max(-y,y-4.85)); lg=max(lg,-max(abs(abs(lx)-.05)-.018,max(w-.03-abs(q.z),.2-mod(y,1.)))); 
  float pr=max(max(abs(q.x)-.62,abs(q.z)-w*.62),min(abs(y-4.62)-.16,min(abs(y-3.72)-.14,min(abs(y-2.72)-.14,abs(y-.55)-.09)))); d=U(d,vec2(min(lg,pr),1.)); d=U(d,vec2(bx(q-vec3(0,.04,0),vec3(1.15,.16,.5)),2.)); }
 d=U(d,vec2(bx(p-vec3(0,1.6,-6.),vec3(.52,.075,15.)),1.)); d=U(d,vec2(bx(vec3(mod(p.x,.0001),p.y,p.z)-vec3(0,1.42,-6.),vec3(0.,.0,0.))+9.,2.));
 vec3 tr=vec3(abs(p.x)-.5,p.y-1.45,mod(p.z,.5)-.25); if(p.z<9.&&p.z>-21.)d=U(d,vec2(min(bx(tr-vec3(0,-.13,0),vec3(.02,.02,.25)),min(bx(tr,vec3(.02,.15,.02)),max(abs(dot(tr.yz,normalize(vec2(.5,.27)))) -.016,max(abs(tr.y)-.14,abs(tr.x)-.02)))),1.));
 float z=p.z; float f; if(z>0.){f=1.78+3.05*pow(clamp(1.-z/9.,0.,1.),1.25);}else if(z>-11.){float t=(z+5.5)/5.5;f=1.85+2.98*t*t;}else{f=1.78+3.05*pow(clamp(1.-(-11.-z)/9.,0.,1.),1.25);}
 float cb=(length(vec2(abs(p.x)-.62,p.y-f))-.045)*.6; d=U(d,vec2(cb,1.)); vec3 su=vec3(abs(p.x)-.62,p.y,mod(p.z,.42)-.21); if(p.y<f)d=U(d,vec2(max(length(su.xz)-.011,1.6-p.y),1.)); else if(abs(p.x)<1.2)d.x=min(d.x,max(.02,(p.y-f)*.5));
 float hl=p.y+.55-(2.2*exp(-pow((p.x+5.5)/3.8,2.)-pow((p.z+19.)/5.,2.))+2.7*exp(-pow((p.x-1.9)/4.,2.)-pow((p.z+23.)/5.,2.))); d=U(d,vec2(hl*.45+.002,5.));
 return d;
#endif
}
vec3 nor(vec3 p,float e){vec2 h=vec2(e,0);return normalize(vec3(map(p+h.xyy).x-map(p-h.xyy).x,map(p+h.yxy).x-map(p-h.yxy).x,map(p+h.yyx).x-map(p-h.yyx).x));}
float cloud(vec2 p,float s){p/=s;float d=bx2(p,vec2(1.,.12))-.12;d=min(d,length(p-vec2(-.35,.22))-.33);d=min(d,length(p-vec2(.25,.32))-.42);d=min(d,length(p-vec2(.75,.14))-.24);return max(d,-p.y-.2)*s;}
void cam(out vec3 ro,out vec3 ta,out float f,out vec3 L,out vec4 sun){
#ifdef WIDE
 ro=vec3(1.9,.6,7.9);ta=vec3(-2.3,.6,0);f=1.93;L=normalize(vec3(.75,.62,.28));sun=vec4(-.5,.3,.27,0);
#elif SC==0
 ro=vec3(3.7,.55,7.2);ta=vec3(-.55,4.3,0);f=2.3;L=normalize(vec3(.75,.62,.28));sun=vec4(-.5,.42,.27,0);
#elif SC==1
 ro=vec3(.9,3.1,8.6);ta=vec3(.1,1.25,0);f=2.85;L=normalize(vec3(-.72,.62,.42));sun=vec4(.42,.66,.27,0);
#elif SC==2
 ro=vec3(3.4,.42,7.6);ta=vec3(0,3.7,0);f=2.32;L=normalize(vec3(-.7,.6,.42));sun=vec4(.44,.34,.3,0);
#elif SC==3
 ro=vec3(.15,1.35,5.6);ta=vec3(-.02,1.5,0);f=1.95;L=normalize(vec3(.62,.75,.45));sun=vec4(0,9,.2,0);
#elif SC==4
 ro=vec3(-2.6,1.15,9.2);ta=vec3(0,2.3,0);f=2.45;L=normalize(vec3(.68,.6,.5));sun=vec4(-.52,.6,.24,0);
#elif SC==6
 ro=vec3(4.2,1.7,8.);ta=vec3(.15,3.95,0);f=2.25;L=normalize(vec3(-.55,.6,.62));
#elif SC==7
 ro=vec3(1.7,1.0,9.6);ta=vec3(-.1,2.62,0);f=2.5;L=normalize(vec3(-.68,.55,.5));
#elif SC==8
 ro=vec3(2.6,.9,9.4);ta=vec3(.15,3.,0);f=2.4;L=normalize(vec3(.72,.62,.46));
#elif SC==9
 ro=vec3(.85,1.3,2.35);ta=vec3(.62,2.0,-3.);f=1.2;L=normalize(vec3(.62,.72,.5));
#elif SC==10
 ro=vec3(.9,1.9,10.5);ta=vec3(0,3.0,0);f=2.75;L=normalize(vec3(-.33,.6,.78));
#elif SC==12
 ro=vec3(1.6,5.2,8.6);ta=vec3(.2,1.88,0);f=3.75;L=normalize(vec3(-.72,.62,.42));
#elif SC==13
 ro=vec3(1.5,4.7,7.2);ta=vec3(.1,.98,0);f=3.5;L=normalize(vec3(-.72,.56,.42));
#elif SC==14
 ro=vec3(.4,3.3,8.4);ta=vec3(.3,1.62,0);f=4.25;L=normalize(vec3(-.62,.62,.62));
#elif SC==15
 ro=vec3(1.5,1.5,8.6);ta=vec3(.02,1.72,0);f=3.3;L=normalize(vec3(-.68,.6,.52));
#elif SC==11
 ro=vec3(3.6,.8,8.6);ta=vec3(-.45,3.95,0);f=2.36;L=normalize(vec3(-.62,.6,.6));
#else
 ro=vec3(4.4,.6,8.2);ta=vec3(-.25,3.05,-1.);f=2.05;L=normalize(vec3(.72,.6,.36));sun=vec4(.5,.66,.25,0);
#endif
}
float lines(float v,float th){float f=fwidth(v);float t=abs(fract(v)-.5)*2.;return smoothstep(th-f*2.,th+f*2.,t);}
vec3 px(vec2 fc){
 vec2 uv=(fc*2.-R)/min(R.x,R.y*.9); vec3 ro,ta,L;float f;vec4 sun;cam(ro,ta,f,L,sun);
 vec3 w=normalize(ta-ro),u=normalize(cross(w,vec3(0,1,0))),v=cross(u,w),rd;
#ifdef WIDE
 uv.y+=.93;
#endif
 rd=normalize(uv.x*u+uv.y*v+f*w);
#ifdef WIDE
 uv.y-=.93;
#endif
 float t=.05;vec2 h=vec2(0);bool hit=false;for(int i=0;i<(SC==5?900:260);i++){h=map(ro+rd*t);if(h.x<.0007*t){hit=true;break;}t+=h.x*.9;if(t>60.)break;}
 if(SC==5&&!hit){if(rd.y<0.){hit=true;t=min(-ro.y/rd.y,59.);h=vec2(0,4);}}
 vec3 p=ro+rd*t;float mt=0.,lit=1.,nl=1.;vec3 n=vec3(0,1,0);
 if(hit&&t<60.){mt=h.y;n=nor(p,.0012*t*.4+.0004);nl=dot(n,L);float s=1.;if(nl>0.){float tt=.012+.002*t;for(int i=0;i<110;i++){float q=map(p+n*(SC==9?.03:.006)+L*tt).x;if(q<.0012){s=0.;break;}tt+=max(q*.9,.004);if(tt>14.)break;}}lit=nl>.02?s:0.;if(SC==7&&mt==7.)lit=nl>.12?1.:0.;if(SC==5&&(mt==5.||(mt==4.&&t>15.)))lit=1.;}
 // sky
 float sd=1e3;float cl=1e3;
#if SC==0
 
#ifdef WIDE
 cl=min(cloud(uv-vec2(-.95,.42),.34),min(cloud(uv-vec2(-.1,-.1),.22),cloud(uv-vec2(1.35,.1),.26)));
#else
 cl=min(cloud(uv-vec2(-.6,.62),.27),cloud(uv-vec2(.86,.02),.24));
#endif

#elif SC==1
 cl=min(cloud(uv-vec2(-.5,.72),.27),cloud(uv-vec2(.62,.86),.2));
#elif SC==2
 cl=min(cloud(uv-vec2(-.6,.38),.27),cloud(uv-vec2(.66,.66),.22));
#elif SC==4
 cl=min(cloud(uv-vec2(.62,.78),.25),cloud(uv-vec2(-.72,.58),.2));
#elif SC==6
 cl=min(cloud(uv-vec2(-.6,.62),.27),cloud(uv-vec2(.68,.3),.22));
#elif SC==7
 cl=min(cloud(uv-vec2(.55,.86),.25),cloud(uv-vec2(-.72,.72),.2));
#elif SC==8
 cl=min(cloud(uv-vec2(.5,.62),.28),cloud(uv-vec2(-.05,.9),.18));
#elif SC==10
 cl=min(cloud(uv-vec2(-.4,.86),.22),cloud(uv-vec2(.5,.94),.17));
#elif SC==11
 cl=min(cloud(uv-vec2(-.62,.5),.28),cloud(uv-vec2(.72,.68),.2));
#elif SC==5
 cl=min(cloud(uv-vec2(.5,.74),.28),cloud(uv-vec2(-.7,.86),.2));
#endif
 if(mt==5.&&SC==5){ if(cl<0.)mt=0.; }
 // C: 0 sky 1 sun 2 cloud 3 lit 4 half 5 shade 6 dark 7 ground lit 8 ground shade 9 accent
 vec3 c;bool top=n.y>.75;
 bool half_=lit>.5&&nl<.42;
 if(ST==0){
  if(mt==0.)c=cl<0.?C[2]:sd<0.?C[1]:C[0];
  else if(mt==1.)c=lit<.5?C[5]:half_?C[4]:C[3];
#if SC==5
  else if(mt==5.)c=C[8];
#endif
  else if(mt==2.)c=lit<.5?C[6]:mix(C[6],C[4],.28);
  else if(mt==3.)c=lit<.5?C[8]:C[7];
  else if(mt==4.){float wv=sin(p.x*2.2+sin(p.z*.9)*2.)+sin(p.z*4.+p.x);c=(wv>1.55&&t<15.)?mix(C[7],C[2],.45):lit<.5?C[8]:C[7];}
  else if(mt==5.)c=lit<.5?C[6]:C[8];
  else if(mt==7.)c=lit<.5?X[1]:half_?mix(X[0],X[1],.35):X[0];
  else if(mt==8.)c=lit<.5?X[3]:X[2];
  else c=lit<.5?mix(C[9],C[6],.35):C[9];
 }else if(ST==1){
  vec3 ink=C[6];vec3 base=C[0];float I=0.;vec2 e=fc/R.y;
  if(mt==0.){float g=fc.y/R.y;if(sd<0.&&cl>0.)base=C[1];else if(cl<0.)base=C[1];else if(sd>.03)I=1.-lines(e.y*64.,mix(.93,.42,smoothstep(.2,1.,g)));}
  else{base=mt==1.||mt==6.?C[1]:C[0];
   float a1=n.y>.7?e.y*96.:abs(n.x)>abs(n.z)?(e.x*.5+e.y*.87)*96.:(e.y*.87-e.x*.5)*96.;
   float cov=lit>.5?(half_?.3:nl<.7?.14:0.):.62;
   if(mt==2.)cov=lit>.5?.6:1.;if(mt==5.)cov=lit>.5?.5:.9;if(mt==3.)cov=lit>.5?.1:.55;if(mt==4.)cov=lit>.5?.34:.6;
   I=cov>.95?1.:cov<.05?0.:lines(a1,1.-cov);
   if(cov>.55&&cov<.7&&mt==1.)I=max(I,lines((e.x*.87-e.y*.5)*96.,.62));}
  c=mix(base,ink,clamp(I,0.,1.));
 }else{
  // three inks: paper, line, and white wherever the light falls
  if(mt==0.)c=sd<0.&&cl>0.?C[1]:cl<0.?C[2]:C[0];
  else if(mt==1.)c=lit<.5?C[5]:C[1];
  else if(mt==3.)c=lit<.5?C[5]:C[7];
  else if(mt==4.){float wv=sin(p.x*2.2+sin(p.z*.9)*2.)+sin(p.z*4.+p.x);c=wv>1.55&&t<15.?C[1]:C[5];}
  else if(mt==6.)c=C[1]; else c=C[5];
 }
 return c;}
void main(){vec3 a=vec3(0);for(int i=0;i<AA;i++)for(int j=0;j<AA;j++)a+=px(gl_FragCoord.xy+(vec2(i,j)+.5)/float(AA)-.5);O=vec4(a/float(AA*AA),1);}
