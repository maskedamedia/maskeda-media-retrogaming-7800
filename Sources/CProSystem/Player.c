#include "Player.h"
#include "libretro.h"
#include "Cartridge.h"
#include "Bios.h"
#include <string.h>

// ProSystem has one global machine. Swift serializes access on the main actor.
static PlayerOutput output;
static uint8_t rgba[320 * 312 * 4];
static uint16_t pad[2];
static int regionOverride;

// Invoked after the cartridge database lookup, before palette and timing setup.
void player_apply_region(void) {
    if (regionOverride == 0 || regionOverride == 1)
        cartridge_region = (uint8_t)regionOverride;
}
static bool loaded;

static bool environment(unsigned command, void *data) {
    switch (command) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        *(const char **)data = "/dev/null";
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        struct retro_variable *option = data;
        if (strcmp(option->key, "prosystem_color_depth")) return false;
        option->value = "24bit";
        return true;
    }
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        return *(enum retro_pixel_format *)data == RETRO_PIXEL_FORMAT_XRGB8888;
    default:
        return false;
    }
}

static void video(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data || w > 320 || h > 312) return;
    output.width = w;
    output.height = h;
    uint8_t *dst = rgba;
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *src = (const uint8_t *)data + y * pitch;
        for (unsigned x = 0; x < w; x++, src += 4) {
            *dst++ = src[2];
            *dst++ = src[1];
            *dst++ = src[0];
            *dst++ = 255;
        }
    }
    output.pixels = rgba;
}

static size_t audio(const int16_t *data, size_t count) {
    output.stereo = data;
    output.samples = count;
    return count;
}

static void poll(void) {}
static int16_t input(unsigned port, unsigned device, unsigned index, unsigned id) {
    return port < 2 && device == RETRO_DEVICE_JOYPAD && index == 0 &&
           id < 16 && (pad[port] & (1u << id));
}

void player_close(void) {
    if (!loaded) return;
    retro_unload_game();
    retro_deinit();
    bios_enabled = false;
    loaded = false;
}

bool player_open(const uint8_t *bytes, size_t size, int region, const char *bios) {
    player_close();
    regionOverride = region;
    cartridge_bank = 0;
    output = (PlayerOutput){0};
    cartridge_flags = 0;
    retro_set_environment(environment);
    retro_set_video_refresh(video);
    retro_set_audio_sample_batch(audio);
    retro_set_input_poll(poll);
    retro_set_input_state(input);
    retro_init();
    struct retro_game_info game = {.path = "game.a78", .data = bytes, .size = size};
    if (!retro_load_game(&game)) {
        retro_deinit();
        return false;
    }
    if (bios && *bios) {
        if (!bios_Load(bios)) {
            retro_unload_game();
            retro_deinit();
            return false;
        }
        bios_enabled = true;
        retro_reset();
    }
    struct retro_system_av_info info = {0};
    retro_get_system_av_info(&info);
    output.fps = info.timing.fps;
    output.rate = info.timing.sample_rate;
    loaded = true;
    return true;
}

PlayerOutput player_run(uint16_t buttons, uint16_t second) {
    if (!loaded) return (PlayerOutput){0};
    pad[0] = buttons;
    pad[1] = second;
    output.samples = 0;
    retro_run();
    return output;
}

size_t player_state_size(void) {
    return loaded ? retro_serialize_size() : 0;
}

bool player_save(void *data, size_t count) {
    return loaded && retro_serialize(data, count);
}

bool player_restore(const void *data, size_t count) {
    if (!loaded || count != retro_serialize_size()) return false;
    if (bios_enabled) cartridge_Store();
    return retro_unserialize(data, count);
}
