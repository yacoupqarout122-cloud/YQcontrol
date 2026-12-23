# Added for YQcontrol (2026). See README.md in this folder.
import sys; sys.path.insert(0,'.')
from train import *
a=[load(n) for n in('train','held','more')]; X=torch.cat([q[0] for q in a]); Y=torch.cat([q[1] for q in a]); print(len(X),flush=True)
m=fit(X,Y,int(sys.argv[1])); torch.save(m.state_dict(),'/tmp/pieces/final.pt'); print('done')
