"""Draws phone screenshots with chess boards, as real apps show them, for the tests. Usage: boards.py OUT COUNT"""
import io, random, sys, json, pathlib
import chess, chess.svg, cairosvg
from PIL import Image, ImageDraw, ImageFont
THEMES = {'green': ('#ebecd0', '#779556', '#302e2b'), 'brown': ('#f0d9b5', '#b58863', '#161512'), 'blue': ('#dee3e6', '#8ca2ad', '#ffffff'),
          'grey': ('#e8e8e8', '#9a9a9a', '#f4f4f6'), 'dark': ('#c5c5d2', '#6f73b2', '#101018'), 'wood': ('#e4c49a', '#a5713e', '#eeeeee')}
W, H = 440, 956
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
def piece(p, size, kind):
    if kind == 'svg':
        return Image.open(io.BytesIO(cairosvg.svg2png(chess.svg.piece(p).encode(), output_width=size, output_height=size))).convert('RGBA')
    im = Image.new('RGBA', (size*4, size*4)); d = ImageDraw.Draw(im); f = ImageFont.truetype(FONT, int(size*3.3))
    solid = '♟♞♝♜♛♚'[p.piece_type-1]; white = p.color
    fill, edge = ((249,249,249,255), (60,60,60,255)) if white else ((84,81,80,255), (45,43,42,255))
    d.text((size*2, size*2.05), solid, font=f, anchor='mm', fill=fill, stroke_width=int(size*.11), stroke_fill=edge)
    return im.resize((size, size), Image.LANCZOS)
def render(board, flipped, theme, kind, last=None, dots=(), margin=0, top=230, coords=True, quality=50, rnd=random):
    light, dark, bg = THEMES[theme]; im = Image.new('RGB', (W, H), bg); d = ImageDraw.Draw(im); s = (W-2*margin)/8
    small = ImageFont.truetype(FONT, 9); big = ImageFont.truetype(FONT, 16); fg = '#ffffff' if sum(Image.new('RGB',(1,1),bg).getpixel((0,0)))<380 else '#222222'
    d.text((20, 70), 'Play vs Computer', font=big, fill=fg); d.text((20, top-40), 'Opponent 1500   05:23', font=big, fill=fg)
    d.text((20, top+W+20), 'You 1500   04:11', font=big, fill=fg)
    for i in range(5): d.rounded_rectangle((20+i*84, 860, 90+i*84, 910), 10, fill='#5c8a3a' if i==2 else '#777777')
    for sq in chess.SQUARES:
        f, r = chess.square_file(sq), chess.square_rank(sq); c, l = (7-f, r) if flipped else (f, 7-r)
        x0, y0 = margin+c*s, top+l*s; box = (round(x0), round(y0), round(x0+s)-1, round(y0+s)-1)
        col = Image.new('RGB', (1,1), light if (f+r) % 2 else dark).getpixel((0,0))
        if last and sq in last: col = tuple(int(a*.5+b*.5) for a, b in zip(col, (245, 246, 90)))
        d.rectangle(box, fill=col)
        if coords and c == 0: d.text((x0+2, y0+1), str(r+1), font=small, fill='#666666')
        if coords and l == 7: d.text((x0+s-8, y0+s-12), 'abcdefgh'[f], font=small, fill='#666666')
        p = board.piece_at(sq)
        if p:
            q = piece(p, round(s*.94), kind); im.paste(q, (round(x0+s*.03), round(y0+s*.03)), q)
        elif sq in dots:
            m, rad = (x0+s/2, y0+s/2), s*.16; d.ellipse((m[0]-rad, m[1]-rad, m[0]+rad, m[1]+rad), fill=tuple(int(a*.85) for a in col))
    b = io.BytesIO(); im.save(b, 'JPEG', quality=quality); return Image.open(b).convert('RGB'), (margin, top, s)
def main(out, count):
    out = pathlib.Path(out); out.mkdir(parents=True, exist_ok=True); rnd = random.Random(7); index = []
    for n in range(count):
        b = chess.Board(); last = None
        for _ in range(0 if n % 8 == 0 else rnd.randrange(1, 110)):
            if b.is_game_over(): break
            m = rnd.choice(list(b.legal_moves)); last = (m.from_square, m.to_square); b.push(m)
        theme = list(THEMES)[n % len(THEMES)]; kind = ['svg', 'font'][n // len(THEMES) % 2]; flipped = rnd.random() < .5
        margin = rnd.choice([0, 0, 0, 8, 16]); top = rnd.choice([150, 199, 230, 262])
        dots = [m.to_square for m in list(b.legal_moves)[:6]] if n % 3 == 0 else ()
        im, box = render(b, flipped, theme, kind, last, dots, margin, top)
        (out/f'{n}.ppm').write_bytes(b'P6\n%d %d\n255\n' % im.size + im.tobytes())
        index.append(dict(file=f'{n}.ppm', fen=b.fen(), flipped=flipped, x=box[0], y=box[1], step=box[2], theme=theme, pieces=kind))
        if n < 12: im.save(out/f'{n}.png')
    (out/'index.json').write_text(json.dumps(index))
if __name__ == '__main__': main(sys.argv[1], int(sys.argv[2]))
