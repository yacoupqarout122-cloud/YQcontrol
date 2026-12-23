# Added for YQcontrol (2026). See README.md in this folder.
"""More training squares: flat pieces, with and without outlines and shading, as many apps draw them."""
import sys; sys.path.insert(0,'.')
import squares, screens, random, functools, numpy as np
from PIL import Image, ImageFilter, ImageChops, ImageFont, ImageDraw
W=[(255,255,255),(249,249,249),(240,240,238),(245,235,215),(235,225,205),(250,230,180),(225,228,232)]
B=[(84,81,80),(92,89,87),(70,66,64),(40,40,42),(25,25,25),(60,45,38),(50,60,80),(110,80,60),(101,96,92)]
SOLID=[s for s in screens.SETS if s not in('disguised',)]+list(squares.FONTS)
@functools.lru_cache(6000)
def flat(s,p,size,t):
    wf,bf,wo,bo,edge,shade,sx,sy,blur,shadow=t; k=3; n=size*k
    if s in squares.FONTS:
        f=ImageFont.truetype(squares.FONTS[s],int(n*.86)); a=Image.new('L',(n,n)); d=ImageDraw.Draw(a); ch=squares.GL[p[1]]; b=d.textbbox((0,0),ch,font=f); d.text(((n-b[2]-b[0])/2,(n-b[3]-b[1])/2),ch,font=f,fill=255)
    else: a=squares.base(s,p,n).getchannel('A').point(lambda v:255 if v>120 else 0)
    # fill the holes: what the outside can't reach
    if p[0]=='w' or s in squares.FONTS:
        m=Image.new('L',(n+2,n+2)); m.paste(a,(1,1)); ImageDraw.floodfill(m,(0,0),128); a=m.crop((1,1,n+1,n+1)).point(lambda v:0 if v==128 else 255)
    a=a.transform((n,n),Image.AFFINE,(1/sx,0,n/2-n/2/sx,0,1/sy,n/2-n/2/sy))
    fill=wf if p[0]=='w' else bf; out=wo if p[0]=='w' else bo; e=max(0,round(edge*k)); outer=a.filter(ImageFilter.MaxFilter(2*e+1)) if e else a
    g=Image.new('RGBA',(n,n)); g.paste(Image.new('RGBA',(n,n),out+(255,)),(0,0),outer)
    y,x=np.mgrid[0:n,0:n]/n; q=np.clip(np.array(fill,np.float32)*(1+shade*((x-.5)*1.2+(y-.5)*.8))[...,None],0,255).astype(np.uint8); g.paste(Image.fromarray(q).convert('RGBA'),(0,0),a)
    g=g.resize((size,size),Image.LANCZOS)
    if blur: g=g.filter(ImageFilter.GaussianBlur(blur))
    if shadow:
        al=g.getchannel('A'); s2=Image.new('RGBA',(size,size)); s2.putalpha(ImageChops.offset(al,0,2).filter(ImageFilter.GaussianBlur(1.2)).point(lambda v:int(v*shadow))); s2.alpha_composite(g); g=s2
    return g
def pick(r):
    wf,bf=r.choice(W),r.choice(B); soft=r.random()<.4
    wo=tuple(int(c*r.uniform(.6,.85)) for c in wf) if soft else r.choice([(60,60,60),(20,20,20),(90,80,70),(120,115,110)])
    bo=tuple(int(c*r.uniform(.4,.8)) for c in bf) if soft or r.random()<.5 else r.choice([(15,15,15),(45,43,42),(230,230,230)])
    return ('flat',wf,bf,wo,bo,r.choice([0,.5,1,1.5,2,3]),r.choice([0,0,-.15,-.3,.2]),r.uniform(.84,1.02),r.uniform(.84,1.02),r.choice([0,0,.4,.7]),r.choice([0,0,0,.3,.5]))
old=squares.pick
def piece(s,p,size):
    t=squares.TINT['v']
    return flat(s,p,size,t[1:]) if t and t[0]=='flat' else squares.tinted(s,p,size,t)
if __name__=='__main__':
    import multiprocessing as mp
    screens.piece=piece; squares.pick=lambda r: pick(r) if r.random()<.8 else old(r)
    with mp.Pool(2) as P: R=P.map(squares.make,[(int(sys.argv[2])+i,100,SOLID) for i in range(int(sys.argv[1]))],chunksize=1)
    X=np.concatenate([r[0] for r in R]); np.savez(sys.argv[3],X=X,Y=np.concatenate([r[1] for r in R]),S=np.array(sum([r[2] for r in R],[]))); print(X.shape)
    i=np.random.default_rng(1).choice(len(X),200,False); Image.fromarray(np.concatenate([np.concatenate(list(X[i[k*20:k*20+20]]),1) for k in range(10)])).save('/tmp/pieces/solid.png')
