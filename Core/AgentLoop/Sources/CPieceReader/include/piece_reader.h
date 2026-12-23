// Added for YQcontrol (2026).
#ifndef PIECE_READER_H
#define PIECE_READER_H

/// Looks at `count` cells of a picture (red, green, blue bytes, row by row). Each cell is a square given
/// by its left, top, width and height in pixels. Writes 13 numbers for each into `scores`, the higher
/// the likelier: empty, then P N B R Q K for white and p n b r q k for black.
void yq_read_pieces(const unsigned char *rgb, int width, int height, const double *cells, int count, float *scores);

#endif
