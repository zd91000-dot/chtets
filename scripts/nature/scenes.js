// Параметры пейзажей. Всё рассчитывается по формулам, ни одной чужой картинки.
const BASE={cam:[0,1.2,-3],look:[0,1.6,10],sun:[.5,.45,.5],sunC:[1,.9,.75],top:[.13,.30,.62],hor:[.58,.72,.88],fogC:[.60,.72,.86],groundA:[.105,.165,.045],groundB:[.30,.27,.25],leafA:[.03,.09,.04],leafB:[.06,.14,.05],waterC:[.02,.10,.14],
fov:1.5,seed:3,H:4.2,S:.16,snow:2,water:-99,valley:0,vw:4,fog:.012,fogH:0,trees:0,treeH:.35,round_:0,cloud:.45,stars:0,aurora:0,wave:.02,road:0,trail:0,expo:1,near_:7,cone:0,sandy:0,sunSize:.99985,amb:1};
const night={sun:[-.4,.5,.3],sunC:[.10,.14,.22],top:[.004,.010,.030],hor:[.020,.045,.075],fogC:[.02,.045,.07],stars:1,cloud:0,sunSize:2,expo:1.7};
const dusk={sun:[.25,.075,1],sunC:[1.36,.50,.16],top:[.05,.10,.33],hor:[.86,.36,.20],fogC:[.44,.24,.28],expo:.60};
const DAYP=['#1d4a1c','#3a7a2a','#7fae3e'],TR=['#4a3a2c','#8a735a','#b99c78'],SIL=['#0b0a12','#120e16','#241820'];
const day={sun:[-.55,.55,.5],sunC:[1.05,.97,.85],top:[.07,.27,.66],hor:[.50,.74,.92],fogC:[.58,.76,.90]};
const ssea={water:0,H:.1,trees:0,cam:[0,.55,-3],look:[0,.62,10],near_:40,waterC:[.02,.08,.12],wave:.10,fov:1.5,fog:.006};
const SCENES={
 'beach-1':{v:{...day,sandy:1,water:0,seed:4,H:1.6,cam:[0,.75,-1.5],look:[1.5,.45,10],cloud:.46,waterC:[.0,.24,.38],wave:.07,fog:.008,trees:0,snow:99,expo:.82},draw(c,W,H){palm(c,W*.10,H*.98,H*.72,.30,3,...DAYP,TR);palm(c,W*.02,H*1.0,H*.52,.22,8,...DAYP,TR)}},
 'beach-2':{v:{...dusk,sandy:1,water:0,seed:9,H:1.2,cam:[0,.7,-1.5],look:[1.2,.55,10],cloud:.55,waterC:[.03,.10,.16],wave:.07,fog:.008,snow:99,sun:[.16,.07,1]},draw(c,W,H){palm(c,W*.90,H*1.02,H*.80,-.26,5,...SIL,SIL);palm(c,W*1.0,H*1.02,H*.58,-.20,11,...SIL,SIL)}},
 'beach-3':{v:{...day,sandy:1,water:0,seed:17,H:2.6,cam:[0,1.6,-2],look:[1,.5,10],cloud:.42,waterC:[.0,.26,.36],wave:.06,fog:.010,snow:99,expo:.82},draw(c,W,H){palm(c,W*.95,H*1.04,H*.66,-.34,21,...DAYP,TR)}},
 'snow-1':{v:{seed:11,snow:-1,H:3.4,S:.2,cam:[0,1.9,-9],look:[0,1.9,10],near_:1,sun:[-.7,.42,.1],fov:1.7,expo:.72}},
 'snow-2':{v:{...dusk,seed:27,snow:-1,H:3.6,S:.2,cam:[0,2.2,-9],look:[0,2.0,10],near_:1,sun:[-.8,.16,-.25],sunC:[1.5,.60,.34],top:[.16,.20,.42],hor:[.80,.52,.55],fogC:[.50,.38,.50],fov:1.7,expo:.72}},
 'snow-3':{v:{seed:33,snow:1.5,water:.95,H:3.4,S:.2,cam:[0,1.15,-8],look:[0,1.5,10],near_:3,sun:[-.6,.35,-.1],fov:1.5,expo:.8,cloud:.5,waterC:[.02,.14,.18],wave:.012,trees:.7,treeH:.24}},
 'ski-1':{v:{seed:41,snow:-1,H:3,S:.2,cam:[0,1.2,-6],look:[0,1.4,10],near_:2,trees:.6,treeH:.5,sun:[.7,.45,-.1],cloud:.4,valley:.5,fov:1.7,expo:.72},draw(c,W,H){skier(c,W*.66,H*.80,H*.115,false,['#e2452f','#ffd34d'],'#1d2b4a');skier(c,W*.36,H*.72,H*.065,true,['#1f8fd6','#f3f6fa'],'#262a33')}},
 'ski-2':{v:{seed:58,snow:-1,H:3.6,S:.2,cam:[0,1.6,-7],look:[0,1.5,10],near_:2,sun:[-.6,.5,-.1],top:[.05,.20,.55],cloud:.3,valley:.4,fov:1.7,expo:.72},draw(c,W,H){skier(c,W*.44,H*.80,H*.13,false,['#ff8a1f','#22314f'],'#20242e')}},
 'roads-1':{v:{seed:14,road:1,snow:1.9,H:3.2,S:.2,cam:[-.2,2.0,-2.6],look:[.9,.7,6],near_:4,trees:.8,treeH:.36,fov:1.35,cloud:.5}},
 'roads-2':{v:{...night,seed:22,road:1,trail:1,snow:1.4,H:3.4,S:.2,cam:[-.2,2.0,-2.6],look:[.9,.9,6],near_:4,trees:.7,treeH:.36,fov:1.35,expo:2.0}},
 'sunset-1':{v:{...dusk,...ssea,seed:6,cloud:.58,look:[1,.9,10],sun:[.12,.06,1]},draw(c,W,H){for(let i=0;i<7;i++)gull(c,W*(.22+.06*i),H*(.24+.05*Math.sin(i*2.3)),H*.018*(1+.4*Math.sin(i)),1+.4*Math.cos(i*3),'#1a1220')}},
 'sunset-2':{v:{...dusk,seed:33,H:3.4,S:.2,snow:1.4,water:.95,wave:.010,cam:[0,1.15,-8],look:[0,1.6,10],near_:3,trees:.8,treeH:.24,sun:[-.75,.17,.30],waterC:[.02,.07,.11],cloud:.52,fov:1.5,fog:.010,expo:.95,sunC:[1.5,.62,.26],top:[.10,.16,.40],hor:[.72,.42,.42],fogC:[.44,.32,.42]}},
 'sunset-3':{v:{...dusk,seed:90,H:3.4,S:.2,snow:99,water:.95,wave:.008,cam:[0,1.25,-8],look:[0,1.55,10],near_:3,trees:.9,treeH:.24,sun:[.16,.13,1],waterC:[.02,.06,.09],cloud:.55,fov:1.4,fog:.02,expo:.85}},
 'forest-1':{v:{seed:77,H:2.4,S:.2,snow:99,cam:[0,1.2,-5],look:[0,1.0,10],near_:2,trees:.99,treeH:.36,water:.5,wave:.010,sun:[-.6,.32,.2],sunC:[1.2,.85,.55],top:[.10,.24,.50],hor:[.62,.68,.74],fogC:[.52,.60,.68],fog:.028,cloud:.5,expo:.9}},
 'forest-2':{v:{seed:63,H:2.2,S:.2,snow:99,round_:1,cam:[0,1.0,-5],look:[0,.8,10],near_:2,trees:.99,treeH:.23,leafA:[.42,.13,.02],leafB:[.55,.32,.03],water:.52,wave:.012,sun:[-.6,.4,-.2],waterC:[.03,.09,.10],cloud:.5}},
 'forest-3':{v:{seed:77,H:2.4,S:.2,snow:99,round_:1,cam:[0,1.2,-5],look:[0,.95,10],near_:2,trees:.99,treeH:.22,leafA:[.03,.10,.02],leafB:[.09,.17,.03],water:.5,wave:.012,sun:[.6,.5,-.1],cloud:.5}},
 'sea-1':{v:{...day,...ssea,seed:5,cloud:.52,wave:.17,waterC:[.0,.16,.24]}},
 'sea-2':{v:{seed:33,H:3.2,S:.2,snow:1.8,water:.90,wave:.008,cam:[0,.95,-7],look:[0,1.2,10],near_:3,trees:.8,treeH:.24,sun:[-.5,.4,-.3],waterC:[.0,.16,.20],cloud:.45,fov:1.4}},
 'doves-1':{v:{...day,...ssea,seed:12,cloud:.55,look:[0,1.9,10],wave:.10},draw(c,W,H){const D=[[.50,.42,.25,-.10,1,0],[.24,.56,.16,.05,-1,0],[.70,.62,.14,-.18,1,0],[.70,.24,.11,-.05,-1,0],[.33,.24,.09,-.12,1,0]];for(const d of D.reverse())dove(c,W*d[0],H*d[1],H*d[2],d[3],d[4],d[5],'#ffffff','#c9d6ea')}},
 'doves-2':{v:{...dusk,...ssea,seed:19,cloud:.5,look:[0,1.7,10],sun:[-.25,.10,1]},draw(c,W,H){const D=[[.56,.42,.24,-.12,1,1],[.34,.32,.15,-.05,-1,1],[.74,.24,.10,-.1,1,1],[.30,.58,.11,.0,1,1]];for(const d of D.reverse())dove(c,W*d[0],H*d[1],H*d[2],d[3],d[4],d[5],'#fff1e2','#d9a08c')}},
 'animals-1':{v:{...dusk,seed:36,H:3,S:.2,snow:99,cam:[0,2.4,-9],look:[0,2.2,10],near_:1,fogH:.75,water:0,fog:.02,cloud:.5,sun:[.05,.12,1]},draw(c,W,H){grass(c,W,H,H*.88,'#0d0a10',3);deer(c,W*.46,H*.89,H*.26,false,'#0d0a10');deer(c,W*.66,H*.89,H*.19,true,'#0d0a10',false)}},
 'animals-2':{v:{...dusk,seed:71,H:2,S:.2,snow:99,cam:[0,1.8,-8],look:[0,1.9,10],near_:1,fogH:.7,water:0,fog:.02,cloud:.58,sun:[-.2,.09,1]},draw(c,W,H){grass(c,W,H,H*.90,'#100b0e',9,.07);horse(c,W*.34,H*.91,H*.20,false,'#100b0e');horse(c,W*.60,H*.92,H*.23,false,'#100b0e');horse(c,W*.82,H*.90,H*.16,false,'#100b0e')}},
 'animals-3':{v:{...dusk,...ssea,seed:29,cloud:.5,look:[-1,.85,10],sun:[-.35,.08,1]},draw(c,W,H){fluke(c,W*.62,H*.70,H*.20,'#10131c','#33303f')}},
 'aurora-1':{v:{...night,seed:33,H:3.2,S:.2,snow:-1,water:.72,wave:.008,aurora:1,cam:[0,.9,-7],look:[0,2.2,10],near_:3,trees:.8,treeH:.28,waterC:[.01,.05,.08],fov:1.2}},
 'aurora-2':{v:{...night,seed:58,H:2.6,S:.2,snow:-1,aurora:1.2,cam:[0,1.3,-7],look:[0,3,10],near_:3,trees:.85,treeH:.5,fov:1.1}},
 'snow-4':{v:{...night,seed:41,snow:-1,H:3.4,S:.2,cam:[0,1.6,-7],look:[0,2.2,10],near_:2,trees:.85,treeH:.32,sunC:[.20,.26,.38],top:[.008,.02,.07],hor:[.05,.10,.20],fogC:[.05,.09,.17],expo:1.7,fov:1.4}},
 'sea-3':{v:{seed:90,H:3.4,S:.2,snow:1.5,water:.95,wave:.006,cam:[0,1.25,-8],look:[0,1.5,10],near_:3,trees:.9,treeH:.22,sun:[-.7,.22,.1],sunC:[1.3,.75,.42],top:[.10,.24,.50],hor:[.66,.62,.62],fogC:[.50,.52,.60],waterC:[.0,.12,.16],cloud:.5,fov:1.4,expo:.8}},
 'forest-4':{v:{...dusk,seed:63,H:2.2,S:.2,snow:99,round_:1,cam:[0,1.0,-5],look:[0,.9,10],near_:2,trees:.99,treeH:.22,leafA:[.05,.10,.02],leafB:[.14,.18,.03],water:.52,wave:.010,sun:[.1,.10,1],waterC:[.03,.06,.07],cloud:.55,expo:.8}},
 'sea-4':{v:{...night,...ssea,seed:15,cloud:.42,sun:[.15,.22,1],sunC:[.55,.62,.75],top:[.006,.014,.045],hor:[.05,.08,.15],fogC:[.05,.08,.14],stars:.8,sunSize:.9997,expo:1.0,look:[.6,1.4,10]}},
};
