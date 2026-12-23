// Added for YQcontrol (2026). A small C door to Stockfish 11, which is GPLv3 (see COPYING.txt).
#ifndef STOCKFISH_BRIDGE_H
#define STOCKFISH_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

// Positions are FEN strings the caller has checked: one king each, no pawns on the first or last
// rank, castling rights only with king and rook at home, the side that just moved not in check.
// Moves are written e2e4 and e7e8q. Every function returns 0 when it worked. Not for use from
// two threads at once.

// All legal moves, separated by spaces; an empty text when there are none.
int yq_chess_legal(const char *fen, char *out, int length);

// The position after one legal move.
int yq_chess_after(const char *fen, const char *move, char *out, int length);

// Whether the side to move is in check: 1, 0, or -1 for a bad position.
int yq_chess_in_check(const char *fen);

// The best move after `moves` (separated by spaces, may be empty) were played from `fen`, found
// within `milliseconds`. `skill` is 0 to 20; 20 is full strength.
int yq_chess_best(const char *fen, const char *moves, int milliseconds, int skill, char *out, int length);

#ifdef __cplusplus
}
#endif
#endif
