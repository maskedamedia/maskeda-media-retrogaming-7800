#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    unsigned width, height;
    double fps, rate;
    const uint8_t *pixels;
    const int16_t *stereo;
    size_t samples;
} PlayerOutput;

bool player_open(const uint8_t *bytes, size_t size, int region, const char *bios);
void player_close(void);
PlayerOutput player_run(uint16_t buttons, uint16_t second);
size_t player_state_size(void);
bool player_save(void *data, size_t count);
bool player_restore(const void *data, size_t count);
