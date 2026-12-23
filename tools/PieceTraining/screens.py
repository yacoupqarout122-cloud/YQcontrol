# Added for YQcontrol (2026). See README.md in this folder.
"""Phone screenshots with real chess piece sets and boards (lichess, for tests and training only)."""
import io, random, pathlib, functools, chess
from PIL import Image, ImageDraw, ImageFont, ImageFilter
P=pathlib.Path('/tmp/lila/public'); FONT='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
ODD={'disguised','mono','letter','shapes','xkcd','horsey','kosal','pixel','icpieces','kiwen-suwi','minimal-warmth','shahi-ivory-brown','spatial','firi','reillycraig'}
SETS=sorted(p.name for p in (P/'piece').iterdir() if p.is_dir() and p.name not in ODD)
FLAT=[('#ebecd0','#779556'),('#f0d9b5','#b58863'),('#dee3e6','#8ca2ad'),('#e8e8e8','#9a9a9a'),('#c5c5d2','#6f73b2'),('#eeeed2','#769656'),('#edd6b0','#b88762'),('#ffffff','#8877b7'),('#f3f3f4','#cfcfd2'),('#d9e4e8','#7b9eb2'),('#ececd7','#4d6d92'),('#fcd8dd','#d98a9a'),('#c8c3bf','#5f5a55'),('#e6e9ee','#3f6f9f'),('#d8d8d8','#57595c')]
BOARDS=[p for p in (P/'images/board').iterdir() if p.suffix in('.png','.jpg') and not any(x in p.name for x in('thumbnail','orig','horsey.','ncf'))]
@functools.lru_cache(None)
def piece(s,p,size):
    import cairosvg
    for ext in('svg','webp','png'):
        f=P/'piece'/s/f'{p}.{ext}'
        if f.exists(): break
    if ext=='svg': return Image.open(io.BytesIO(cairosvg.svg2png(f.read_bytes(),output_width=size*2,output_height=size*2))).convert('RGBA').resize((size,size),Image.LANCZOS)
    return Image.open(f).convert('RGBA').resize((size,size),Image.LANCZOS)
@functools.lru_cache(40)
def texture(f,n): return Image.open(f).convert('RGB').resize((n,n),Image.LANCZOS)
def rgb(h): return tuple(int(h[i:i+2],16) for i in(1,3,5))
def shot(board,rnd,sets=SETS,W=440,H=956):
    s=rnd.choice(sets); flipped=rnd.random()<.5; bg=rnd.choice(['#302e2b','#161512','#ffffff','#f4f4f6','#101018','#262421','#ede9e0'])
    bar=rnd.choice([0]*6+[10,14]); margin=rnd.choice([0]*5+[4,8,12,16,24]); right=margin if not bar else rnd.choice([0,4]); x0=margin+bar; n=W-x0-right; top=rnd.randrange(130,300)
    im=Image.new('RGB',(W,H),bg); d=ImageDraw.Draw(im); fg='#ffffff' if sum(rgb(bg))<380 else '#222222'; big=ImageFont.truetype(FONT,16); small=ImageFont.truetype(FONT,9)
    d.text((20,70),rnd.choice(['Play vs Computer','Rapid 10 min','Puzzles','Game Review']),font=big,fill=fg)
    for y,t in((top-38,'Opponent 1500'),(top+n+14,'You 1500')):
        d.rectangle((12,y-4,40,y+24),fill=rnd.choice(['#888','#5a8','#a66'])); d.text((50,y),t+'   0'+str(rnd.randrange(1,9))+':2'+str(rnd.randrange(9)),font=big,fill=fg)
    for i in range(5): d.rounded_rectangle((16+i*84,870,86+i*84,912),10,fill=rnd.choice(['#5c8a3a','#777777','#444444']))
    if bar: d.rectangle((margin,top,margin+bar-1,top+n),fill='#403d39'); d.rectangle((margin,top+rnd.randrange(60,n-60),margin+bar-1,top+n),fill='#ffffff')
    st=n/8; box=lambda c,l:(round(x0+c*st),round(top+l*st),round(x0+(c+1)*st)-1,round(top+(l+1)*st)-1)
    if rnd.random()<.6:
        a,b=map(rgb,rnd.choice(FLAT))
        for c in range(8):
            for l in range(8): d.rectangle(box(c,l),fill=a if (c+l)%2==0 else b)
        light,dark=a,b
    else:
        im.paste(texture(rnd.choice(BOARDS),n),(x0,top)); light,dark=(240,230,200),(120,100,80)
    cell=lambda sq:(7-chess.square_file(sq),chess.square_rank(sq)) if flipped else (chess.square_file(sq),7-chess.square_rank(sq))
    def tint(sq,col,al):
        b=box(*cell(sq)); r=im.crop((b[0],b[1],b[2]+1,b[3]+1)); im.paste(Image.blend(r,Image.new('RGB',r.size,col),al),(b[0],b[1]))
    marks=[]
    if board.move_stack and rnd.random()<.85:
        m=board.peek(); col=rnd.choice([(255,255,51),(155,199,0),(246,246,105),(100,170,255),(205,210,106)]); al=rnd.uniform(.35,.6); marks=[m.from_square,m.to_square]
        for q in marks: tint(q,col,al)
    if board.is_check() and rnd.random()<.7: tint(board.king(board.turn),(235,60,50),.55)
    sel=None
    if rnd.random()<.2 and list(board.legal_moves):
        sel=rnd.choice(list(board.legal_moves)).from_square; tint(sel,(120,150,60),.45)
    if rnd.random()<.7:
        side=rnd.random()<.5
        for i in range(8):
            f='abcdefgh'[7-i if flipped else i]; r=str(i+1 if flipped else 8-i); b=box(i,7); q=box(0 if side else 7,i)
            d.text((b[0]+2 if rnd.random()<0 else b[2]-7,b[3]-11),f,font=small,fill=light if i%2==0 else dark); d.text(((q[0]+2) if side else q[2]-8,q[1]+1),r,font=small,fill=dark if i%2==0 else light)
    sc=rnd.uniform(.84,1.0); size=round(st*sc); off=(st-size)/2
    for sq,p in board.piece_map().items():
        c,l=cell(sq); g=piece(s,('w' if p.color else 'b')+p.symbol().upper(),size); im.paste(g,(round(x0+c*st+off),round(top+l*st+off)),g)
    if sel is not None:
        ov=Image.new('RGBA',im.size); o=ImageDraw.Draw(ov)
        for m in board.legal_moves:
            if m.from_square!=sel: continue
            c,l=cell(m.to_square); x,y=x0+(c+.5)*st,top+(l+.5)*st
            if board.piece_at(m.to_square): o.ellipse((x-st*.46,y-st*.46,x+st*.46,y+st*.46),outline=(0,0,0,60),width=5)
            else: o.ellipse((x-st*.16,y-st*.16,x+st*.16,y+st*.16),fill=(0,0,0,50))
        im.paste(ov,(0,0),ov)
    b=io.BytesIO(); im.save(b,'JPEG',quality=rnd.choice([40,50,50,60,75])); im=Image.open(b).convert('RGB')
    return im,dict(set=s,flipped=flipped,x=x0,y=top,step=st,marks=marks,fen=board.fen())
def position(rnd):
    b=chess.Board()
    for _ in range(rnd.choice([0,1,2]+[rnd.randrange(3,30)]*4+[rnd.randrange(30,120)]*4)):
        if b.is_game_over(): break
        ms=list(b.legal_moves); caps=[m for m in ms if b.is_capture(m)]; b.push(rnd.choice(caps) if caps and rnd.random()<.3 else rnd.choice(ms))
    return b
