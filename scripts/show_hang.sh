#!/bin/bash
# Стек первых зависаний в сообщениях запуска: адреса убраны, потоки без движения сокращены.
for n in 1 2 3; do
  [ -f out/hang$n.txt ] || continue
  python3 - out/hang$n.txt $n <<'P'
import re,sys
t=open(sys.argv[1],errors='replace').read().split('\n')
head=t[0]; blocks=[];cur=[]
for l in t[1:]:
    if re.match(r'^    \d+ Thread',l): blocks.append(cur);cur=[]
    l=re.sub(r'\s*\[0x[0-9a-f,x. ]+\]','',l); l=re.sub(r'\(in ([^)]*)\)',r'(\1)',l); l=re.sub(r' \+ [\d,.x a-f]+$','',l)
    l=re.sub(r'^[ +!:|]*\d+ ','',l); cur.append(l[:150])
blocks.append(cur)
main=blocks[1] if len(blocks)>1 else []
vlc=[b for b in blocks[2:] if any(k in '\n'.join(b) for k in ('VLC','vlc','vout'))]
out=[head+'\n'+'\n'.join(main[-45:])]+['\n'.join(b[-16:]) for b in vlc[:14]]
text='\n---\n'.join(out)
for i in range(0,min(len(text),9000),3000):
    print('::notice title=hang%s::%s'%(sys.argv[2],text[i:i+3000].replace('%','%25').replace('\n','%0A')))
P
done
exit 0
