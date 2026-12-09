/* GBAB - thin C bridge over the mGBA core, used by the iOS app (Swift).
 *
 * Thread-safety: every function may be called from any thread, except where
 * noted. The emulator itself runs on its own thread (mCoreThread).
 */
#ifndef GBAB_H
#define GBAB_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GBAB_WIDTH 240
#define GBAB_HEIGHT 160
#define GBAB_STATE_SLOTS 10

/* Key bits for gbab_set_keys (same order as the GBA KEYINPUT register). */
enum {
	GBAB_KEY_A = 1 << 0,
	GBAB_KEY_B = 1 << 1,
	GBAB_KEY_SELECT = 1 << 2,
	GBAB_KEY_START = 1 << 3,
	GBAB_KEY_RIGHT = 1 << 4,
	GBAB_KEY_LEFT = 1 << 5,
	GBAB_KEY_UP = 1 << 6,
	GBAB_KEY_DOWN = 1 << 7,
	GBAB_KEY_R = 1 << 8,
	GBAB_KEY_L = 1 << 9,
};

/* Cheat code formats for gbab_cheat_add. */
enum {
	GBAB_CHEAT_AUTO = 0,
	GBAB_CHEAT_GAMESHARK = 1,
	GBAB_CHEAT_ACTION_REPLAY = 2,
	GBAB_CHEAT_CODEBREAKER = 3,
	GBAB_CHEAT_VBA = 4,
};

/* Return codes. */
enum {
	GBAB_OK = 0,
	GBAB_ERR_ARG = -1,
	GBAB_ERR_LOAD = -2,
	GBAB_ERR_STATE = -3,   /* wrong state for this call (not loaded, linked, ...) */
	GBAB_ERR_IO = -4,
	GBAB_ERR_CHEAT = -5,
	GBAB_ERR_LINK = -6,
	GBAB_ERR_BUSY = -7,    /* a game is already in link (multi-play) mode: leave the Cable Club first */
};

/* Link status values returned by gbab_link_status. */
enum {
	GBAB_LINK_NONE = 0,
	GBAB_LINK_LOCAL = 1,        /* two cores in this process */
	GBAB_LINK_NET_WAITING = 2,  /* network driver attached, waiting for the peer */
	GBAB_LINK_NET_CONNECTED = 3,
	GBAB_LINK_NET_LOST = 4,
};

typedef struct GBAB GBAB;

/* ---- lifecycle ---- */
GBAB* gbab_create(void);
/* Stops the thread (if running) and frees everything. Unlinks first if needed. */
void gbab_destroy(GBAB* g);

/* Loads a ROM. savePath is the battery save file (created if missing).
 * biosPath may be NULL (mGBA then uses its built-in HLE BIOS). */
int gbab_load_rom(GBAB* g, const char* romPath, const char* savePath, const char* biosPath);
int gbab_start(GBAB* g);
void gbab_set_paused(GBAB* g, int paused);
int gbab_is_paused(GBAB* g);
/* Soft reset (like pressing the console's reset: RAM is cleared, the battery
 * save is kept). Blocks until the core has done it. Do not call from the
 * thread that renders video/audio callbacks of this core. */
void gbab_reset(GBAB* g);
/* Number of resets done so far (manual or by the key chord). */
uint32_t gbab_reset_count(GBAB* g);
/* Battery save: forces everything the game wrote to the .sav file to be
 * flushed to storage now. Safe to call at any time (the app calls it when it
 * goes to the background). Returns GBAB_OK also when there is nothing to flush. */
int gbab_flush_save(GBAB* g);

/* NUL-terminated, truncated to n. Empty string when no game is loaded. */
void gbab_game_title(GBAB* g, char* out, size_t n);
void gbab_game_code(GBAB* g, char* out, size_t n);

/* ---- video ---- */
/* Copies the latest finished frame as 240x160 pixels of 4 bytes each, byte
 * order R,G,B,X (stride = 240 pixels). Returns a frame counter that changes
 * for every new frame. */
uint32_t gbab_copy_frame(GBAB* g, uint32_t* dst);

/* ---- audio ----
 * gbab_audio_render is meant to be called from the platform audio callback.
 * Writes exactly `frames` interleaved stereo int16 frames at outRate Hz
 * (silence when there is nothing to play). Returns the number of frames that
 * were real audio (the rest is silence). */
size_t gbab_audio_render(GBAB* g, int16_t* out, size_t frames, unsigned outRate);
/* When 0, this core is not paced by the audio callback (used for the
 * background player in a local link). Default 1. */
void gbab_set_audio_active(GBAB* g, int active);

/* ---- input ---- */
/* Pressed keys as a GBAB_KEY_* mask. While every key of the soft-reset chord
 * is down, the game does not see those keys (so a game-side reset or menu does
 * not react to them) and, after the hold time, the game is soft-reset once. */
void gbab_set_keys(GBAB* g, uint32_t keys);
/* chord: GBAB_KEY_* mask (default A+B+START+SELECT, like the console); 0
 * disables the feature. holdMs: how long the chord must stay down, 0..10000
 * (default 1000). */
void gbab_set_soft_reset(GBAB* g, uint32_t chord, int holdMs);

/* ---- speed ----
 * multiplier 1.0 = normal. > 1.0 = fast forward at exactly that speed.
 * <= 0 = unlimited (as fast as the device allows).
 * Audio is muted while above 1.0 when muteWhileFF is non-zero; otherwise it is
 * played sped up (pitched). Range for fixed speeds: 0.25 .. 32. */
void gbab_set_speed(GBAB* g, float multiplier);
float gbab_get_speed(GBAB* g);
void gbab_set_mute_when_ff(GBAB* g, int mute);

/* ---- save states ----
 * Each slot is a file chosen by the caller (10 slots => 10 paths). Not
 * available while linked (returns GBAB_ERR_STATE).
 * A state includes the game's battery save: loading one restores the game AND
 * its save to that moment (the .sav file is rewritten and flushed). Back the
 * .sav up first if the player might want the newer progress. */
int gbab_state_save(GBAB* g, const char* path);
int gbab_state_load(GBAB* g, const char* path);

/* ---- cheats ----
 * `codes` may hold several lines separated by newlines (or ';' or ',').
 * Returns a cheat id >= 0, or a negative error. */
int gbab_cheat_add(GBAB* g, const char* name, const char* codes, int type, int enabled);
int gbab_cheat_set_enabled(GBAB* g, int id, int enabled);
int gbab_cheat_remove(GBAB* g, int id);
void gbab_cheat_clear(GBAB* g);

/* ---- memory (debug/tests) ---- */
uint32_t gbab_read8(GBAB* g, uint32_t address);
uint32_t gbab_read16(GBAB* g, uint32_t address);
uint32_t gbab_read32(GBAB* g, uint32_t address);
uint32_t gbab_frame_count(GBAB* g);

/* ---- link: two games in this process ----
 * `a` becomes player 1 (master), `b` player 2. Both must be loaded and
 * started. Neither may already be linked. Returns GBAB_ERR_BUSY when either
 * game is already in multi-play mode (it must be connected first, then enter
 * the Cable Club / trade room). */
int gbab_link_local(GBAB* a, GBAB* b);
void gbab_unlink_local(GBAB* a, GBAB* b);

/* ---- link: another device (Bluetooth / Wi-Fi through the app) ----
 * role 0 = master (host), 1 = slave (guest). The transport must deliver
 * whole messages. `send` may be called from any thread and must not block. */
typedef void (*gbab_send_fn)(void* ctx, const uint8_t* data, size_t len);
int gbab_link_net_attach(GBAB* g, int role, gbab_send_fn send, void* ctx);
/* Master only: how long (ms, 0..100, default 8) one transfer may wait for the
 * slave's answer. Slower links still work: answers arrive one transfer late. */
void gbab_link_net_set_wait_ms(GBAB* g, int ms);
/* Call once the transport is up (sends the hello). */
void gbab_link_net_hello(GBAB* g);
/* Feed a message from the transport. Any thread. */
void gbab_link_net_receive(GBAB* g, const uint8_t* data, size_t len);
void gbab_link_net_detach(GBAB* g);

int gbab_link_status(GBAB* g);

/* Quality of the network link, for a status line in the UI. Counters run since
 * the link was attached. Returns 0 (and zeroes `out`) when no network link is attached. */
typedef struct {
	uint32_t requests;    /* master: transfers started; slave: transfers announced to it */
	uint32_t answers;     /* master: slave words received; slave: words sent back */
	uint32_t dropped;     /* words lost to a full queue (the link was >~1 s behind) */
	uint32_t unanswered;  /* master: transfers the slave never answered */
	uint32_t silent;      /* master: transfers that completed without the slave's word */
	int32_t rtt_ms;       /* master: smoothed round trip in ms, -1 = not measured yet */
	int32_t backlog;      /* words waiting to be used; how many transfers behind the link runs */
	int32_t max_backlog;
} gbab_net_stats;
int gbab_link_net_stats(GBAB* g, gbab_net_stats* out);

#ifdef __cplusplus
}
#endif

#endif
