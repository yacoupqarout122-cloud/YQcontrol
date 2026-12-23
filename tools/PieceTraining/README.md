# How the piece reader was trained

`Core/AgentLoop/Sources/CPieceReader/piece_weights.h` holds 69,021 numbers learned from about 475,000
squares of drawn phone screens: 35 piece styles and 23 boards of lichess (https://github.com/lichess-org/lila,
licences in its COPYING.md), three fonts, 15 pairs of plain colours, changed colours, marks, dots and JPEG noise. None of those
pictures are in this repository or in the app.

    git clone --depth 1 --filter=blob:none --sparse https://github.com/lichess-org/lila.git /tmp/lila
    git -C /tmp/lila sparse-checkout set public/piece public/images/board
    pip install chess cairosvg pillow numpy torch; mkdir /tmp/pieces
    python3 squares.py 30         # training squares, and others in nine styles kept apart
    python3 train.py 16           # learns without those nine and tests on them
    python3 squares.py 0 32       # more squares, in all styles
    python3 final.py 15           # learns from everything
    python3 flat.py 34 90000 /tmp/pieces/solid.npz; python3 flat.py 20 700000 /tmp/pieces/solid2.npz
    python3 more.py 9             # goes on learning, with flat pieces like those of many apps (it took two rounds)
    python3 export.py /tmp/pieces/flat.pt ../../Core/AgentLoop/Sources/CPieceReader/piece_weights.h

Measured on 23 December 2026: of 138 whole boards in the seven usual styles it had never seen, 135 were
read without a mistake; of 41 in two unusual ones (pixels, and pieces drawn as mitres and wreaths), 7.
The final one, which has seen all styles, read 199 of 200 new boards
without a mistake, and 146 of 150 with flat pieces.
