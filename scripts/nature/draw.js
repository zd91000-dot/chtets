function tone(h,k){const n=parseInt(h.slice(1),16);return`rgb(${[n>>16,n>>8&255,n&255].map(x=>Math.min(255,x*k|0))})`}
// Рисунки поверх пейзажа: пальмы, лыжники, голуби, животные. Координаты в долях высоты кадра.
function rnd(s){return()=>{s=(s*16807)%2147483647;return s/2147483647}}
function smooth(c,p,close=true){c.beginPath();const n=p.length;if(close){c.moveTo((p[n-1][0]+p[0][0])/2,(p[n-1][1]+p[0][1])/2);for(let i=0;i<n;i++){const q=p[(i+1)%n];c.quadraticCurveTo(p[i][0],p[i][1],(p[i][0]+q[0])/2,(p[i][1]+q[1])/2)}c.closePath()}else{c.moveTo(...p[0]);for(let i=1;i<n-1;i++)c.quadraticCurveTo(p[i][0],p[i][1],(p[i][0]+p[i+1][0])/2,(p[i][1]+p[i+1][1])/2);c.lineTo(...p[n-1])}}
function palm(c,x,y,h,lean,seed,dark,mid,lit,trunk){const r=rnd(seed),tx=x+lean*h,ty=y-h;
 const P=t=>[x+lean*h*t*t,y-h*t+.05*h*Math.sin(t*3)*Math.abs(lean)];
 for(let i=0;i<150;i++){const t=i/150,[a,b]=P(t),w=h*(.030-.014*t+.018*Math.exp(-t*14))*(i%4==0?1.12:1),g=c.createLinearGradient(a-w,0,a+w,0);g.addColorStop(0,trunk[0]);g.addColorStop(.6,trunk[1]);g.addColorStop(1,trunk[2]);c.fillStyle=g;c.beginPath();c.ellipse(a,b,w,h*.0075,lean*.3,0,7);c.fill();for(let j=0;j<16;j++){const u=(r()*2-1)*w*.95;c.strokeStyle=r()<.5?'rgba(30,20,12,.30)':'rgba(255,235,205,.13)';c.lineWidth=h*.0007;c.beginPath();c.moveTo(a+u,b-h*.004);c.lineTo(a+u+(r()-.5)*h*.004,b+h*.006);c.stroke()}}
 const n=19,F=[];for(let i=0;i<n;i++)F.push([Math.PI*(.94+(i*7%n)/n*1.14)+.10*(r()-.5),h*(.36+.12*r()),i]);
 F.forEach(([a,L,i],k)=>{const s=Math.sin(a),cx=Math.cos(a),dr=(.12+.40*Math.abs(cx)+.22*r())*L,col=k<n*.4?dark:k<n*.75?mid:lit,Q=t=>[tx+cx*L*t*(1-.10*t),ty+s*L*t*.80+dr*t*t];
  const N=130;for(let j=3;j<N;j++){const t=j/N,[px,py]=Q(t),[qx,qy]=Q(t+.01),an=Math.atan2(qy-py,qx-px),l=L*.31*Math.sin(Math.PI*Math.pow(t,.62)*.93+.10)*(.82+.32*r());
   for(const d of[-1,1]){const b=an+d*(1.0-.5*t)+(r()-.5)*.16,mx=px+Math.cos(b)*l*.55,my=py+Math.sin(b)*l*.45,ex=px+Math.cos(b)*l,ey=py+Math.sin(b)*l+l*.34*(1+.5*r()),w=h*.0033*(1-.45*t),nx=-Math.sin(b)*w,ny=Math.cos(b)*w,k=(d<0?1.10:.70)*(.72+.45*r())*(.72+.40*t);
    const g=c.createLinearGradient(px,py,ex,ey);g.addColorStop(0,tone(col,k*.72));g.addColorStop(.45,tone(col,k*1.08));g.addColorStop(1,tone(r()<.12?'#b59a4a':col,k*1.02));c.fillStyle=g;c.beginPath();c.moveTo(px-nx*.5,py-ny*.5);c.quadraticCurveTo(mx-nx*1.5,my-ny*1.5,ex,ey);c.quadraticCurveTo(mx+nx*1.5,my+ny*1.5,px+nx*.5,py+ny*.5);c.fill();
    if(dark[1]!='0'){c.strokeStyle=tone(col,k*1.35);c.lineWidth=h*.0005;c.beginPath();c.moveTo(px,py);c.quadraticCurveTo(mx,my,ex,ey);c.stroke()}}}
  for(let t=0;t<.98;t+=.01){const q=Q(t),e=Q(t+.02);c.strokeStyle=tone(k<n*.4?dark:mid,1.25-.2*t);c.lineCap='round';c.lineWidth=h*.0062*(1-.8*t);c.beginPath();c.moveTo(...q);c.lineTo(...e);c.stroke()}});
 for(let i=0;i<5;i++){const a=tx+(i-2)*h*.015,b=ty+h*(.024+.012*(i%2)),g=c.createRadialGradient(a-h*.005,b-h*.006,0,a,b,h*.016);g.addColorStop(0,trunk[2]);g.addColorStop(.35,trunk[1]);g.addColorStop(1,tone(trunk[0],.6));c.fillStyle=g;c.beginPath();c.ellipse(a,b,h*.0135,h*.0165,(i-2)*.2,0,7);c.fill()}}
function dove(c,x,y,s,rot,up,flip,light,shadow){c.save();c.translate(x,y);c.scale(flip?-s:s,s);c.rotate(rot);
 const fe=(ax,ay,an,l,w,a)=>{c.save();c.translate(ax,ay);c.rotate(an);const g=c.createLinearGradient(0,-w,l*.3,w);g.addColorStop(0,light);g.addColorStop(1,a);c.fillStyle=g;c.beginPath();c.moveTo(0,-w*.4);c.bezierCurveTo(l*.35,-w,l*.85,-w*.9,l,0);c.bezierCurveTo(l*.85,w*.7,l*.35,w,0,w*.4);c.fill();c.strokeStyle='rgba(70,85,120,.13)';c.lineWidth=.004;c.stroke();c.restore()};
 const wing=(sx,sy,a0,k,dim)=>{const wx=sx+Math.cos(a0)*.34*k,wy=sy+Math.sin(a0)*.34*k;for(let i=0;i<9;i++){const t=i/9;fe(sx+(wx-sx)*t,sy+(wy-sy)*t,a0+(up>0?-1:1)*(1.55-.45*t),.34*k,.045,dim)}for(let i=0;i<10;i++){const t=i/9;fe(wx,wy,a0+(up>0?-1:1)*(1.10-1.18*t),(.40+.22*Math.sin(t*2.2))*k,.038,dim)}
  for(let i=0;i<8;i++){const t=i/8;fe(sx+(wx-sx)*t,sy+(wy-sy)*t,a0+(up>0?-1:1)*(1.35-.6*t),.17*k,.05,light)}c.lineCap='round';c.strokeStyle=light;c.lineWidth=.065;c.beginPath();c.moveTo(sx,sy);c.lineTo(wx,wy);c.stroke()};
 wing(.06,-.03,-(up>0?1.05:-.85),.92,shadow);
 for(let i=0;i<9;i++)fe(-.24,.0,Math.PI-.42+i*.105,.36,.035,shadow);
 let g=c.createLinearGradient(0,-.12,0,.13);g.addColorStop(0,light);g.addColorStop(1,shadow);c.fillStyle=g;smooth(c,[[-.32,-.01],[-.12,-.10],[.12,-.11],[.26,-.14],[.36,-.15],[.42,-.09],[.37,-.03],[.24,.05],[.05,.11],[-.18,.07]]);c.fill();
 c.fillStyle='#c98f86';c.beginPath();c.moveTo(.405,-.115);c.lineTo(.465,-.085);c.lineTo(.405,-.075);c.fill();c.fillStyle='#2a1a1a';c.beginPath();c.arc(.365,-.105,.010,0,7);c.fill();
 wing(.02,-.05,-(up>0?1.45:-1.2),1.05,shadow);c.restore()}
function skier(c,x,y,s,flip,jacket,pants){c.save();c.translate(x,y);c.scale(flip?-s:s,s);const L=(w,col,...p)=>{c.strokeStyle=col;c.lineWidth=w;c.lineCap='round';c.lineJoin='round';c.beginPath();c.moveTo(...p[0]);p.slice(1).forEach(q=>c.lineTo(...q));c.stroke()};
 const r=rnd(7);c.fillStyle='rgba(60,90,140,.35)';c.beginPath();c.ellipse(-.35,.10,.75,.07,.16,0,7);c.fill();
 for(let i=0;i<520;i++){const t=r(),a=-(.15+.75*r());c.fillStyle=`rgba(255,255,255,${.55*(1-t)})`;c.beginPath();c.arc(-.35-t*1.5,.02+a*t*.75,.012+.05*r()*t,0,7);c.fill()}
 c.rotate(.16);L(.035,'#1b1d24',[-.62,.05],[.52,.05],[.64,.0]);L(.035,'#c22',[-.52,.0],[.60,.0],[.72,-.05]);
 L(.13,pants,[-.02,.0],[.17,-.27],[-.12,-.42]);L(.13,pants,[.10,-.02],[.27,-.25],[-.08,-.42]);L(.09,'#111',[-.02,.0],[.02,-.09]);L(.09,'#111',[.10,-.02],[.14,-.10]);
 L(.21,jacket[0],[-.10,-.45],[.12,-.74]);L(.13,jacket[1],[-.04,-.44],[.17,-.70]);L(.085,jacket[0],[.10,-.72],[.24,-.52],[.40,-.56]);L(.02,'#333',[.40,-.62],[.12,-.40],[-.55,-.30]);
 c.fillStyle='#e9b28f';c.beginPath();c.arc(.24,-.88,.075,0,7);c.fill();c.fillStyle=jacket[1];c.beginPath();c.arc(.21,-.91,.10,Math.PI*.82,Math.PI*2.05);c.fill();L(.05,'#141821',[.21,-.89],[.315,-.88]);c.restore()}
// Силуэты животных: точки контура, лапы и рога линиями разной толщины.
function limb(c,p,w0,w1){for(let i=0;i<p.length-1;i++)for(let t=0;t<=1;t+=.04){const k=(i+t)/(p.length-1);c.beginPath();c.arc(p[i][0]+(p[i+1][0]-p[i][0])*t,p[i][1]+(p[i+1][1]-p[i][1])*t,(w0+(w1-w0)*k)/2,0,7);c.fill()}}
function deer(c,x,y,s,flip,col,antlers=true){c.save();c.translate(x,y);c.scale(flip?-s:s,s);c.fillStyle=col;
 smooth(c,[[-.42,-.86],[-.30,-.95],[-.05,-.93],[.18,-.97],[.32,-1.07],[.42,-1.20],[.48,-1.31],[.56,-1.35],[.67,-1.27],[.78,-1.20],[.76,-1.14],[.62,-1.14],[.56,-1.06],[.48,-.90],[.36,-.74],[.22,-.64],[-.05,-.62],[-.26,-.66],[-.40,-.70]]);c.fill();
 limb(c,[[-.33,-.76],[-.36,-.52],[-.44,-.38],[-.40,-.03]],.19,.032);limb(c,[[-.27,-.72],[-.24,-.50],[-.31,-.36],[-.27,-.03]],.17,.032);limb(c,[[.25,-.74],[.25,-.38],[.25,-.03]],.14,.032);limb(c,[[.32,-.76],[.35,-.40],[.36,-.03]],.13,.032);
 for(const q of[-.39,-.26,.26,.37]){c.beginPath();c.moveTo(q-.025,-.05);c.lineTo(q+.045,0);c.lineTo(q-.03,0);c.fill()}
 smooth(c,[[-.42,-.88],[-.49,-.80],[-.46,-.72],[-.41,-.76]]);c.fill();smooth(c,[[.48,-1.31],[.36,-1.37],[.34,-1.32],[.45,-1.25]]);c.fill();c.translate(0,.13);
 if(antlers){c.strokeStyle=col;c.lineCap='round';for(const[k,o]of[[1,0],[.86,.05]]){c.lineWidth=.026;const b=[[.50+o,-1.45],[.40+o,-1.64*k-.1*(1-k)],[.38+o,-1.84*k],[.52+o,-2.02*k]];smooth(c,b,false);c.stroke();c.lineWidth=.018;for(const[p,q]of[[[.45+o,-1.55],[.66+o,-1.66]],[[.40+o,-1.70],[.60+o,-1.82]],[[.385+o,-1.80],[.24+o,-1.98]],[[.44+o,-1.92],[.40+o,-2.10]]]){c.beginPath();c.moveTo(p[0],p[1]*(k<1?.95:1));c.quadraticCurveTo((p[0]+q[0])/2+.05,(p[1]+q[1])/2+.05,q[0],q[1]*(k<1?.94:1));c.stroke()}}}c.restore()}
function horse(c,x,y,s,flip,col){c.save();c.translate(x,y);c.scale(flip?-s:s,s);c.fillStyle=col;
 smooth(c,[[-.50,-.88],[-.38,-1.0],[-.12,-.95],[.14,-1.0],[.30,-1.12],[.46,-1.36],[.58,-1.47],[.66,-1.45],[.78,-1.28],[.86,-1.18],[.82,-1.11],[.70,-1.16],[.60,-1.20],[.52,-1.04],[.42,-.80],[.24,-.66],[-.08,-.64],[-.32,-.68],[-.50,-.74]]);c.fill();
 limb(c,[[-.40,-.80],[-.58,-.52],[-.80,-.42],[-.98,-.22]],.25,.045);limb(c,[[-.34,-.76],[-.30,-.50],[-.50,-.34],[-.64,-.10]],.22,.045);limb(c,[[.30,-.78],[.58,-.62],[.52,-.40],[.64,-.24]],.17,.045);limb(c,[[.34,-.80],[.72,-.74],[.90,-.56],[1.02,-.40]],.16,.045);
 smooth(c,[[-.48,-.94],[-.70,-1.08],[-.98,-.98],[-1.18,-.80],[-.94,-.86],[-.72,-.86],[-.52,-.80]]);c.fill();
 for(let i=0;i<16;i++){const t=i/15,a=.24+.34*t,b=-1.08-.40*t;smooth(c,[[a+.06,b+.04],[a-.08,b-.10],[a-.30,b-.07+.05*Math.sin(i*2.1)],[a-.12,b+.02]]);c.fill()}
 smooth(c,[[.57,-1.46],[.555,-1.58],[.62,-1.48]]);c.fill();c.restore()}
function gull(c,x,y,s,k,col){c.save();c.translate(x,y);c.scale(s,s);c.fillStyle=col;smooth(c,[[-1,-.28*k],[-.5,-.40*k],[-.10,-.06],[.06,-.10],[.12,-.06],[.52,-.44*k],[1,-.20*k],[.5,-.30*k],[.12,.08],[-.02,.10],[-.12,.04],[-.52,-.27*k]]);c.fill();c.restore()}
function fluke(c,x,y,s,col,edge){c.save();c.translate(x,y);c.scale(s,s);const g=c.createLinearGradient(0,-1,0,0);g.addColorStop(0,edge);g.addColorStop(.35,col);c.fillStyle=g;
 smooth(c,[[-.17,.02],[-.13,-.30],[-.08,-.55],[-.30,-.66],[-.68,-.78],[-1.02,-1.02],[-1.0,-1.08],[-.62,-1.06],[-.25,-.98],[0,-.86],[.25,-.98],[.62,-1.06],[1.0,-1.08],[1.02,-1.02],[.68,-.78],[.30,-.66],[.08,-.55],[.13,-.30],[.17,.02]]);c.fill();
 const r=rnd(5);for(let i=0;i<420;i++){const a=(r()-.5)*2.2,t=r();c.fillStyle=`rgba(255,238,222,${.5*r()})`;c.beginPath();c.arc(a*.62,.03-Math.pow(r(),3)*.42*(1-Math.abs(a)*.6),.006+.022*r(),0,7);c.fill()}
 for(let i=0;i<34;i++){const a=(r()-.5)*1.7;c.strokeStyle=`rgba(225,240,255,${.45*r()})`;c.lineWidth=.008;c.beginPath();c.moveTo(a,-.70-.2*r()*(1-Math.abs(a)));c.lineTo(a*.99,-.35+.3*r());c.stroke()}c.restore()}
function grass(c,W,H,y,col,seed,hh=.10){const r=rnd(seed);c.fillStyle=col;c.fillRect(0,y,W,H-y);c.strokeStyle=col;for(let i=0;i<W*.9;i++){const x=r()*W,l=H*hh*(.25+.75*r()*r()),b=(r()-.4)*l*.7;c.lineWidth=H*.0016*(.6+r());c.beginPath();c.moveTo(x,y+H*.01);c.quadraticCurveTo(x,y-l*.6,x+b,y-l);c.stroke()}}
// Рисует фигуру отдельно, затем накладывает свет сверху, тень снизу и мелкую фактуру, чтобы она не выглядела плоской.
function lit(c,W,H,x,y,s,warm,fn){const o=document.createElement('canvas');o.width=W;o.height=H;const g=o.getContext('2d');fn(g);g.globalCompositeOperation='source-atop';
 let q=g.createLinearGradient(x-s*.3,y-s,x+s*.25,y+s*.12);q.addColorStop(0,warm);q.addColorStop(.42,'rgba(255,255,255,0)');q.addColorStop(1,'rgba(18,28,60,.62)');g.fillStyle=q;g.fillRect(0,0,W,H);
 const r=rnd(77);for(let i=0;i<5200;i++){const a=x+(r()-.5)*2.6*s,b=y+(r()-.75)*2.2*s,l=s*(.02+.06*r()),d=r()<.5;g.strokeStyle=d?`rgba(15,22,48,${.13*r()})`:`rgba(255,250,240,${.12*r()})`;g.lineWidth=s*.006;g.beginPath();g.moveTo(a,b);g.lineTo(a+l*.7,b+l);g.stroke()}
 c.save();c.filter=`blur(${H*.0007}px)`;c.drawImage(o,0,0);c.restore()}
const _d=dove,_s=skier;
dove=function(c,x,y,s,rot,up,flip,light,shadow){lit(c,c.canvas.width,c.canvas.height,x,y+s*.15,s,light=='#ffffff'?'rgba(255,255,255,.30)':'rgba(255,196,120,.45)',g=>_d(g,x,y,s,rot,up,flip,light,shadow))};
skier=function(c,x,y,s,...a){lit(c,c.canvas.width,c.canvas.height,x,y,s,'rgba(255,255,255,.35)',g=>_s(g,x,y,s,...a))};
