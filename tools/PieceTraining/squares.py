# Added for YQcontrol (2026). See README.md in this folder.
"""Training squares: 48x48 crops, 1.3 squares wide, from phone pictures in many styles."""
import sys, io, random, functools, numpy as np, chess
sys.path.insert(0,'.')
import screens
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops
FONTS={'f-dejavu':'/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf','f-dejavub':'/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf','f-freeserif':'/usr/share/fonts/truetype/freefont/FreeSerif.ttf'}
EXTRA=['icpieces','kosal','pixel','spatial','firi','reillycraig']
GL=dict(K='♚',Q='♛',R='♜',B='♝',N='♞',P='♟'); OL=dict(K='♔',Q='♕',R='♖',B='♗',N='♘',P='♙')
base=screens.piece.__wrapped__
@functools.lru_cache(None)
def fontpiece(s,p,size):
    n=size*2; f=ImageFont.truetype(FONTS[s],int(n*.92)); g=Image.new('RGBA',(n,n)); d=ImageDraw.Draw(g); x=n/2; ch=GL[p[1]]
    b=d.textbbox((0,0),ch,font=f); o=((n-b[2]-b[0])/2,(n-b[3]-b[1])/2)
    if p[0]=='w':
        d.text(o,ch,font=f,fill='#fff',stroke_width=max(1,n//40),stroke_fill='#222'); 
        # inner lines from the outline sign
        d.text(o,OL[p[1]],font=f,fill='#222')
    else: d.text(o,ch,font=f,fill='#1c1c1c',stroke_width=max(1,n//60),stroke_fill='#1c1c1c')
    return g.resize((size,size),Image.LANCZOS)
TINT={'v':None}
@functools.lru_cache(4000)
def tinted(s,p,size,t):
    g=fontpiece(s,p,size) if s in FONTS else base(s,p,size)
    if not t: return g
    kind,wc,bc,sx,sy,sh,blur,shadow=t
    if kind:
        a=np.asarray(g).astype(np.float32); L=(a[...,:3]@[.3,.59,.11])/255
        c=np.array(wc if p[0]=='w' else bc,np.float32)
        if p[0]=='w': r=L[...,None]*c
        else: r=c+(255-c)*np.clip(L[...,None],0,1)*.75
        a[...,:3]=np.clip(r,0,255); g=Image.fromarray(a.astype(np.uint8),'RGBA')
    n=size; g=g.transform((n,n),Image.AFFINE,(1/sx,sh,n/2-n/2/sx-sh*n/2,0,1/sy,n/2-n/2/sy),Image.BICUBIC)
    if blur: g=g.filter(ImageFilter.GaussianBlur(blur))
    if shadow:
        a=g.getchannel('A'); s2=Image.new('RGBA',(n,n)); s2.putalpha(ImageChops.offset(a,1,2).filter(ImageFilter.GaussianBlur(1.5)).point(lambda v:int(v*shadow))); s2.alpha_composite(g); g=s2
    return g
def pick(r):
    if r.random()<.4: return None
    W=[(255,255,255),(245,235,215),(250,220,160),(235,205,160),(225,225,230),(255,240,200),(200,225,245),(240,200,130)]; B=[(25,25,25),(60,40,28),(90,55,35),(30,40,70),(75,75,80),(20,50,40),(95,25,30),(50,50,55),(110,70,45),(60,30,80)]
    return (r.random()<.5,r.choice(W),r.choice(B),r.uniform(.88,1.05),r.uniform(.88,1.05),r.uniform(-.08,.08),r.choice([0,0,.4,.8]),r.choice([0,0,0,.35,.6]))
screens.piece=lambda s,p,size: tinted(s,p,size,TINT['v'])
NAMES='.PNBRQKpnbrqk'
def make(args):
    seed,n,sets=args; r=random.Random(seed); X=[];Y=[];S=[]
    for i in range(n):
        TINT['v']=pick(r); b=screens.position(r)
        if r.random()<.25: # more of the rare pieces
            b=chess.Board(None); sq=list(range(64)); r.shuffle(sq)
            for q,c in zip(sq,'KkQqRrBbNnPpQqRrBbNnQqBbNnRrPpQqBbNnKk'[:r.randrange(14,36)]): b.set_piece_at(q,chess.Piece.from_symbol(c))
            b.turn=r.random()<.5
        try: im,e=screens.shot(b,r,sets)
        except Exception as x: 
            if i<3: print('skip',repr(x)[:80]); 
            continue
        si=e['set']; a=im; st=e['step']; m=.15*st
        for c in range(64):
            f,k=(7-c%8,c//8) if e['flipped'] else (c%8,7-c//8); p=b.piece_at(chess.square(f,k))
            if not p and r.random()<.62: continue
            x=e['x']+c%8*st; y=e['y']+c//8*st
            X.append(np.asarray(a.resize((48,48),Image.BILINEAR,box=None) if False else a.transform((48,48),Image.EXTENT,(x-m,y-m,x+st+m,y+st+m),Image.BILINEAR))); Y.append(NAMES.index(p.symbol()) if p else 0); S.append(si)
    return np.array(X,np.uint8),np.array(Y,np.uint8),S
if __name__=='__main__' and len(sys.argv)>2:
    import multiprocessing as mp
    ALL=screens.SETS+EXTRA+list(FONTS)
    with mp.Pool(2) as p: R=p.map(make,[(50000+i,100,ALL) for i in range(int(sys.argv[2]))],chunksize=1)
    np.savez('/tmp/pieces/more.npz',X=np.concatenate([r[0] for r in R]),Y=np.concatenate([r[1] for r in R]),S=np.array(sum([r[2] for r in R],[])))
elif __name__=='__main__':
    import multiprocessing as mp, time
    HELD=['cardinal','staunty','merida','maestro','mpchess','rhosgfx','governor','california','spatial']
    ALL=screens.SETS+EXTRA+list(FONTS); tr=[s for s in ALL if s not in HELD]; t=time.time()
    jobs=[(100+i,100,tr) for i in range(int(sys.argv[1]))]+[(9000+i,60,HELD) for i in range(10)]
    with mp.Pool(2) as p: R=p.map(make,jobs,chunksize=1)
    k=int(sys.argv[1]); cat=lambda R:(np.concatenate([r[0] for r in R]),np.concatenate([r[1] for r in R]),sum([r[2] for r in R],[]))
    for n,q in(('train',R[:k]),('held',R[k:])):
        X,Y,S=cat(q); np.savez(f'/tmp/pieces/{n}.npz',X=X,Y=Y,S=np.array(S)); print(n,X.shape,np.bincount(Y))
    print(round(time.time()-t),'s'); 
    X=np.load('/tmp/pieces/train.npz')['X']; i=np.random.default_rng(1).choice(len(X),200,False); Image.fromarray(np.concatenate([np.concatenate(list(X[i[k*20:k*20+20]]),1) for k in range(10)])).save('/tmp/pieces/crops.png')
