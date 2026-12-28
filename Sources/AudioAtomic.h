#pragma once
#include <stdint.h>

// Independent words shared with Core Audio. Never take a lock in the IO callback.
_Static_assert(__atomic_always_lock_free(sizeof(uint32_t), 0), "32-bit atomics required");
static inline uint32_t MCLoad(const uint32_t *p) {
    return __atomic_load_n(p, __ATOMIC_RELAXED);
}
static inline void MCStore(uint32_t *p, uint32_t value) {
    __atomic_store_n(p, value, __ATOMIC_RELAXED);
}

#include <math.h>

// Six constant-Q bandpass filters. Only the audio callback mutates the delay lines.
typedef struct {
    float b, a1, a2, z1, z2, energy, smooth;
    uint32_t level;
} MCBand;

static inline void MCBandInit(MCBand *band, double hz, double rate) {
    double w = 6.283185307179586 * hz / rate;
    double alpha = sin(w) / 2.4;
    *band = (MCBand){ .b = alpha / (1 + alpha), .a1 = -2 * cos(w) / (1 + alpha),
        .a2 = (1 - alpha) / (1 + alpha), .smooth = 1 - exp(-1 / (0.055 * rate)) };
}

static inline void MCMeasure(MCBand *bands, const float *data, int count, int stride) {
    for (int i = 0; i < 6; i++) {
        MCBand *f = &bands[i];
        float z1 = f->z1, z2 = f->z2, e = f->energy;
        for (int n = 0; n < count; n += stride) {
            float x = data[n] * f->b;
            float y = x + z1;
            z1 = z2 - f->a1 * y;
            z2 = -x - f->a2 * y;
            e += f->smooth * (y * y - e);
        }
        f->z1 = z1; f->z2 = z2; f->energy = e;
        MCStore(&f->level, (uint32_t)(1000000 * fminf(1, sqrtf(e))));
    }
}
static inline uint32_t MCLevel(const MCBand *bands, int index) {
    return MCLoad(&bands[index].level);
}
