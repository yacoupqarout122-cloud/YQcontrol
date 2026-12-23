# Added for YQcontrol (2026). See README.md in this folder.
"""Draws whole screens for the tests: python3 boards.py OUT COUNT"""
import json, pathlib, random, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import screens, squares
def main(out, count):
    out = pathlib.Path(out); out.mkdir(parents=True, exist_ok=True); r = random.Random(2024); index = []
    for n in range(count):
        squares.TINT['v'] = None if n % 3 else squares.pick(r); b = screens.position(r); im, e = screens.shot(b, r, screens.SETS + squares.EXTRA)
        (out/f'{n}.ppm').write_bytes(b'P6\n%d %d\n255\n' % im.size + im.tobytes())
        index.append(dict(file=f'{n}.ppm', fen=b.fen(), flipped=e['flipped'], x=e['x'], y=e['y'], step=e['step'], theme=e['set'], marked=bool(e['marks'])))
    (out/'index.json').write_text(json.dumps(index))
if __name__ == '__main__': main(sys.argv[1], int(sys.argv[2]))
