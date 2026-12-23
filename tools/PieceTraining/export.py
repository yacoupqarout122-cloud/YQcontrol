# Added for YQcontrol (2026). See README.md in this folder.
import torch, sys
sd=torch.load(sys.argv[1]); o=['// Added for YQcontrol (2026). What the piece reader learned: whole numbers, one scale and one offset per output.']
for k,n in enumerate('abcde',1):
    w=sd[n+'.weight'].flatten(1); s=w.abs().amax(1).clamp(min=1e-6)/127; q=(w/s[:,None]).round().clamp(-127,127).to(torch.int8).flatten().tolist()
    o.append(f'static const signed char yq_w{k}[{len(q)}] = {{'); o+=[','.join(map(str,q[i:i+48]))+',' for i in range(0,len(q),48)]; o.append('};')
    for t,v in(('s',s),('b',sd[n+'.bias'])): o.append(f'static const float yq_{t}{k}[{len(v)}] = {{'+','.join(f'{float(x):.7g}f' if '.' in f'{float(x):.7g}' or 'e' in f'{float(x):.7g}' else f'{float(x):.7g}.0f' for x in v)+'};')
open(sys.argv[2],'w').write('\n'.join(o)+'\n')
