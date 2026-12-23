// Added for YQcontrol (2026).
//
// A small neural network that tells chess pieces apart. It was trained for this app, on squares drawn
// in 38 styles of pieces on 38 kinds of boards (see tools/PieceTraining); piece_weights.h holds what it
// learned.
// Three layers of 3x3 filters, each halving the picture, and two full layers. No calls to anything.
#include "include/piece_reader.h"
#include "piece_weights.h"

enum { SIDE = 32 };

/// One value of the picture between its pixels.
static float sample(const unsigned char *rgb, int width, int height, double x, double y, int channel) {
    if (x < 0) x = 0;
    if (y < 0) y = 0;
    if (x > width - 1) x = width - 1;
    if (y > height - 1) y = height - 1;
    int left = (int)x, top = (int)y;
    int right = left + 1 < width ? left + 1 : left, bottom = top + 1 < height ? top + 1 : top;
    float a = (float)(x - left), b = (float)(y - top);
    const unsigned char *up = rgb + (long)top * width * 3 + channel, *down = rgb + (long)bottom * width * 3 + channel;
    return (up[left * 3] * (1 - a) + up[right * 3] * a) * (1 - b) + (down[left * 3] * (1 - a) + down[right * 3] * a) * b;
}

/// A 3x3 filter layer with steps of two, one pixel of zeros around, and negative results cut off.
static void filter(const float *in, int channels, int side, float *out, int filters, const signed char *weights, const float *scale, const float *bias) {
    int half = side / 2;
    for (int f = 0; f < filters; f++) {
        const signed char *w = weights + f * channels * 9;
        for (int row = 0; row < half; row++) {
            for (int column = 0; column < half; column++) {
                float sum = 0;
                for (int c = 0; c < channels; c++) {
                    const float *plane = in + c * side * side;
                    for (int j = 0; j < 3; j++) {
                        int y = row * 2 + j - 1;
                        if (y < 0 || y >= side) continue;
                        for (int i = 0; i < 3; i++) {
                            int x = column * 2 + i - 1;
                            if (x >= 0 && x < side) sum += plane[y * side + x] * w[c * 9 + j * 3 + i];
                        }
                    }
                }
                sum = sum * scale[f] + bias[f];
                out[(f * half + row) * half + column] = sum > 0 ? sum : 0;
            }
        }
    }
}

static void full(const float *in, int inputs, float *out, int outputs, const signed char *weights, const float *scale, const float *bias) {
    for (int o = 0; o < outputs; o++) {
        float sum = 0;
        for (int i = 0; i < inputs; i++) sum += in[i] * weights[o * inputs + i];
        out[o] = sum * scale[o] + bias[o];
    }
}

void yq_read_pieces(const unsigned char *rgb, int width, int height, const double *cells, int count, float *scores) {
    float picture[3 * SIDE * SIDE], first[16 * 16 * 16], second[32 * 8 * 8], third[48 * 4 * 4], fourth[64];
    for (int cell = 0; cell < count; cell++) {
        double x = cells[cell * 4], y = cells[cell * 4 + 1], stepX = cells[cell * 4 + 2] / SIDE, stepY = cells[cell * 4 + 3] / SIDE;
        // Big squares are averaged over several spots, so that nothing between them is missed.
        int spots = (int)((stepX > stepY ? stepX : stepY) / 1.4) + 1;
        for (int c = 0; c < 3; c++) {
            for (int row = 0; row < SIDE; row++) {
                for (int column = 0; column < SIDE; column++) {
                    float sum = 0;
                    for (int j = 0; j < spots; j++)
                        for (int i = 0; i < spots; i++)
                            sum += sample(rgb, width, height, x + (column + (i + 0.5) / spots) * stepX - 0.5, y + (row + (j + 0.5) / spots) * stepY - 0.5, c);
                    picture[(c * SIDE + row) * SIDE + column] = sum / (spots * spots) / 255 - 0.5f;
                }
            }
        }
        filter(picture, 3, 32, first, 16, yq_w1, yq_s1, yq_b1);
        filter(first, 16, 16, second, 32, yq_w2, yq_s2, yq_b2);
        filter(second, 32, 8, third, 48, yq_w3, yq_s3, yq_b3);
        full(third, 768, fourth, 64, yq_w4, yq_s4, yq_b4);
        for (int i = 0; i < 64; i++) if (fourth[i] < 0) fourth[i] = 0;
        full(fourth, 64, scores + cell * 13, 13, yq_w5, yq_s5, yq_b5);
    }
}
