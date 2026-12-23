# Added for YQcontrol (2026). See README.md in this folder.
import sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F, time
torch.set_num_threads(2); torch.manual_seed(0)
def load(n,drop=()):
    z=np.load(f'/tmp/pieces/{n}.npz'); k=~np.isin(z['S'],['f-freesans',*drop]); return torch.from_numpy(z['X'][k]).permute(0,3,1,2),torch.from_numpy(z['Y'][k]).long(),z['S'][k]
class Net(nn.Module):
    def __init__(s):
        super().__init__(); s.a=nn.Conv2d(3,16,3,2,1); s.b=nn.Conv2d(16,32,3,2,1); s.c=nn.Conv2d(32,48,3,2,1); s.d=nn.Linear(768,64); s.e=nn.Linear(64,13); s.p=nn.Dropout(.25)
    def forward(s,x):
        x=F.relu(s.a(x)); x=F.relu(s.b(x)); x=F.relu(s.c(x)); return s.e(s.p(F.relu(s.d(s.p(x.flatten(1))))))
def crop(x,jit=0,g=None):
    """32x32 of exactly the square (48 px = 1.3 squares), moved and stretched a little when training."""
    n=len(x); s=1/1.3
    if jit: sc=s*(1+torch.empty(n,2).uniform_(-.07,.07)); t=torch.empty(n,2).uniform_(-.1,.1)
    else: sc=torch.full((n,2),s); t=torch.zeros(n,2)
    th=torch.zeros(n,2,3); th[:,0,0]=sc[:,0]; th[:,1,1]=sc[:,1]; th[:,:,2]=t
    return F.grid_sample(x.float()/255,F.affine_grid(th,(n,3,32,32),align_corners=False),mode='bilinear',align_corners=False)
def colour(x):
    n=len(x); x=x*torch.empty(n,1,1,1).uniform_(.85,1.1)+torch.empty(n,1,1,1).uniform_(-.05,.05); x=x*torch.empty(n,3,1,1).uniform_(.92,1.08)
    k=(torch.rand(n)<.15).view(-1,1,1,1); x=torch.where(k,x.mean(1,keepdim=True),x); return (x+torch.randn_like(x)*.015).clamp(0,1)
def test(m,X,Y,S,show=True):
    m.eval(); o=[]
    with torch.no_grad():
        for i in range(0,len(X),2000): o.append(m(crop(X[i:i+2000])-.5))
    p=torch.cat(o).argmax(1); ok=(p==Y).numpy(); r=ok.mean()
    if show:
        for s in sorted(set(S)): print(f'   {s:12s} {ok[S==s].mean()*100:.2f}%',end='')
        print(); C=np.zeros((13,13),int); np.add.at(C,(Y.numpy(),p.numpy()),1); np.fill_diagonal(C,0); N='.PNBRQKpnbrqk'; print('   mixups',[(N[a],N[b],int(C[a,b])) for a,b in sorted(zip(*np.where(C>0)),key=lambda q:-C[q])[:10]])
    m.train(); return r
def fit(X,Y,epochs,held=None):
    m=Net(); o=torch.optim.AdamW(m.parameters(),2e-3,weight_decay=2e-3); B=256; n=len(X); st=epochs*(n//B); sch=torch.optim.lr_scheduler.OneCycleLR(o,4e-3,total_steps=st+1); t=time.time()
    print('weights',sum(p.numel() for p in m.parameters()))
    for ep in range(epochs):
        i=torch.randperm(n); L=0
        for k in range(n//B):
            j=i[k*B:k*B+B]; l=F.cross_entropy(m(colour(crop(X[j],1))-.5),Y[j],label_smoothing=.03); o.zero_grad(); l.backward(); o.step(); sch.step(); L+=l.item()
        if held is not None and (ep%4==3 or ep==epochs-1): print(ep,round(L/k,3),'held-out styles',round(test(m,*held,show=ep==epochs-1)*100,2),'%',round(time.time()-t),'s',flush=True)
    return m
if __name__=='__main__':
    tr=load('train'); he=load('held'); print(len(tr[0]),len(he[0]))
    m=fit(tr[0],tr[1],int(sys.argv[1]),he); torch.save(m.state_dict(),'/tmp/pieces/held.pt')
