# Added for YQcontrol (2026). See README.md in this folder.
import sys; sys.path.insert(0,'.')
import train; from train import *
def part(n,share):
    x,y,s=load(n); i=torch.randperm(len(x))[:int(len(x)*share)]; return x[i].clone(),y[i].clone()
a=[part(*q) for q in(('train',.45),('held',1),('more',.45),('solid',.9),('solid2',1))]; n=sum(len(q[0]) for q in a); X=torch.empty((n,3,48,48),dtype=torch.uint8); Y=torch.cat([q[1] for q in a]); k=0
while a: x=a.pop(0)[0]; X[k:k+len(x)]=x; k+=len(x); del x
print(len(X),flush=True)
class Net2(train.Net):
    def __init__(s):
        super().__init__(); s.load_state_dict(torch.load('/tmp/pieces/final.pt'))
train.Net=Net2
m=train.fit(X,Y,int(sys.argv[1])); torch.save(m.state_dict(),'/tmp/pieces/flat.pt'); print('done')
