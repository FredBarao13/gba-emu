/* Integration tests for the GBAB bridge, run on a synthetic ROM (see
 * testrom.S). Usage: test_gbab <rom.gba> [filter]
 * Exit status 0 = all checks passed. */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gbab.h"

#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define IW 0x03000000u
#define A_FRAME (IW + 0x00)
#define A_KEYS (IW + 0x04)
#define A_TIMER_COPY (IW + 0x11)
#define A_MULTI (IW + 0x20)
#define A_COUNT (IW + 0x28)
#define A_SIOCNT (IW + 0x2C)
#define A_LOG (IW + 0x300)
#define A_LINKFLAG (IW + 0x34)
#define SRAM 0x0E000000u
#define LINK_POLL GBAB_KEY_SELECT /* test ROM: polling link mode */
#define LINK_IRQ GBAB_KEY_L       /* test ROM: serial-interrupt link mode, like the games */
#define CHORD (GBAB_KEY_A | GBAB_KEY_B | GBAB_KEY_SELECT | GBAB_KEY_START)

static int g_pass, g_fail;
static const char* g_rom;
static const char* g_self;
static char g_tmp[256];

#define CHECK(cond, ...) \
	do { \
		if (cond) { \
			++g_pass; \
		} else { \
			++g_fail; \
			printf("  FAIL line %d: ", __LINE__); \
			printf(__VA_ARGS__); \
			printf("\n"); \
		} \
	} while (0)

static int64_t now_ms(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void sleep_ms(int ms) {
	struct timespec ts = {.tv_sec = ms / 1000, .tv_nsec = (long) (ms % 1000) * 1000000L};
	nanosleep(&ts, NULL);
}

static void* watchdog(void* arg) {
	(void) arg;
	sleep(240);
	printf("WATCHDOG: test run hung (deadlock?)\n");
	fflush(stdout);
	_exit(3);
	return NULL;
}

/* ---- real-time audio consumer, like the platform audio callback ---- */
struct Pump {
	GBAB* g;
	volatile int run;
	pthread_t th;
	atomic_long calls;
	atomic_long realFrames;
};

static void* pump_main(void* a) {
	struct Pump* p = a;
	int16_t buf[512 * 2];
	struct timespec next;
	clock_gettime(CLOCK_MONOTONIC, &next);
	while (p->run) {
		size_t got = gbab_audio_render(p->g, buf, 512, 48000);
		atomic_fetch_add(&p->calls, 1);
		atomic_fetch_add(&p->realFrames, (long) got);
		next.tv_nsec += 10666667L; /* 512 frames at 48 kHz */
		if (next.tv_nsec >= 1000000000L) {
			next.tv_sec += 1;
			next.tv_nsec -= 1000000000L;
		}
		clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
	}
	return NULL;
}

static void pump_start(struct Pump* p, GBAB* g) {
	p->g = g;
	p->run = 1;
	atomic_store(&p->calls, 0);
	atomic_store(&p->realFrames, 0);
	pthread_create(&p->th, NULL, pump_main, p);
}

static void pump_stop(struct Pump* p) {
	p->run = 0;
	pthread_join(p->th, NULL);
}

/* ---- helpers ---- */

static GBAB* make(const char* tag, int audioActive) {
	GBAB* g = gbab_create();
	char save[400];
	snprintf(save, sizeof(save), "%s/%s.sav", g_tmp, tag);
	int r = gbab_load_rom(g, g_rom, save, NULL);
	CHECK(r == GBAB_OK, "load_rom(%s) = %d", tag, r);
	gbab_set_audio_active(g, audioActive);
	r = gbab_start(g);
	CHECK(r == GBAB_OK, "start(%s) = %d", tag, r);
	return g;
}

static bool wait_counter(GBAB* g, uint32_t min, int timeoutMs) {
	int64_t end = now_ms() + timeoutMs;
	while (now_ms() < end) {
		if (gbab_read32(g, A_FRAME) >= min) {
			return true;
		}
		sleep_ms(2);
	}
	return false;
}

/* Waits for N more video frames, whatever the speed. */
static void wait_frames(GBAB* g, uint32_t n) {
	uint32_t start = gbab_frame_count(g);
	int64_t end = now_ms() + 20000;
	while (gbab_frame_count(g) < start + n && now_ms() < end) {
		sleep_ms(1);
	}
}

static double measure_fps(GBAB* g, int ms) {
	uint32_t f0 = gbab_frame_count(g);
	int64_t t0 = now_ms();
	sleep_ms(ms);
	uint32_t f1 = gbab_frame_count(g);
	int64_t t1 = now_ms();
	return (double) (f1 - f0) * 1000.0 / (double) (t1 - t0);
}

#define BASE_FPS 59.7275

static bool near(double v, double target, double tol) {
	return v >= target * (1.0 - tol) && v <= target * (1.0 + tol);
}

/* ---- tests ---- */

static void test_basic(void) {
	printf("[basic] load / run / keys / video / pause / reset\n");
	GBAB* bad = gbab_create();
	char save[400];
	snprintf(save, sizeof(save), "%s/bad.sav", g_tmp);
	CHECK(gbab_load_rom(bad, "/nonexistent.gba", save, NULL) == GBAB_ERR_LOAD, "missing ROM must fail");
	CHECK(gbab_load_rom(NULL, g_rom, save, NULL) == GBAB_ERR_ARG, "NULL handle must fail");
	CHECK(gbab_start(bad) == GBAB_ERR_STATE, "start without ROM must fail");
	gbab_destroy(bad);

	GBAB* g = make("basic", 0);
	char title[32], code[8];
	gbab_game_title(g, title, sizeof(title));
	gbab_game_code(g, code, sizeof(code));
	CHECK(strcmp(title, "GBABTEST") == 0, "title '%s'", title);
	CHECK(strcmp(code, "AGBT") == 0, "code '%s'", code);

	CHECK(wait_counter(g, 30, 5000), "ROM never reached frame 30");
	CHECK(gbab_read32(g, 0x08000003) >> 24 == 0, "bus read sanity"); /* branch opcode byte read via 32-bit */

	gbab_set_keys(g, GBAB_KEY_A | GBAB_KEY_START);
	wait_frames(g, 4);
	uint32_t keys = gbab_read32(g, A_KEYS);
	CHECK(keys == 0x9, "keys word 0x%X, want 0x9", keys);

	uint32_t px[GBAB_WIDTH * GBAB_HEIGHT];
	uint32_t f1 = gbab_copy_frame(g, px);
	CHECK(px[0] == 0xFF0000FFu, "pixel0 0x%08X, want 0xFF0000FF (red)", px[0]);
	uint32_t r5 = 9;
	uint32_t r8 = ((r5 << 3) & 0xF8) | ((r5 >> 2) & 0x7);
	CHECK(px[1] == (0xFF000000u | r8), "pixel1 0x%08X, want 0x%08X (keys as color)", px[1], 0xFF000000u | r8);
	wait_frames(g, 3);
	uint32_t f2 = gbab_copy_frame(g, px);
	CHECK(f2 != f1, "frame counter did not change (%u)", f2);

	gbab_set_keys(g, 0);
	wait_frames(g, 4);
	CHECK(gbab_read32(g, A_KEYS) == 0, "keys not released");

	gbab_set_soft_reset(g, 0, 0); /* so that every key reaches the game */
	gbab_set_keys(g, 0xFFFFFFFFu); /* out-of-range bits must be masked */
	wait_frames(g, 4);
	CHECK(gbab_read32(g, A_KEYS) == 0x3FF, "keys mask 0x%X", gbab_read32(g, A_KEYS));
	gbab_set_keys(g, 0);

	gbab_set_paused(g, 1);
	CHECK(gbab_is_paused(g) == 1, "paused flag");
	uint32_t c1 = gbab_read32(g, A_FRAME);
	sleep_ms(150);
	uint32_t c2 = gbab_read32(g, A_FRAME);
	CHECK(c1 == c2, "paused but counter moved %u -> %u", c1, c2);
	gbab_set_paused(g, 0);
	CHECK(wait_counter(g, c1 + 5, 5000), "did not resume");
	gbab_destroy(g);

	/* reset (paced so the counter is easy to observe) */
	g = make("reset", 1);
	struct Pump p;
	pump_start(&p, g);
	CHECK(wait_counter(g, 40, 8000), "did not reach 40 frames");
	gbab_reset(g);
	sleep_ms(200);
	uint32_t after = gbab_read32(g, A_FRAME);
	CHECK(after < 40, "counter %u after reset, expected a restart", after);
	CHECK(gbab_reset_count(g) == 1, "reset count %u", gbab_reset_count(g));
	pump_stop(&p);
	gbab_destroy(g);
}

static void test_speed(void) {
	printf("[speed] audio-paced emulation speed, fast forward, clamping\n");
	GBAB* g = make("speed", 1);
	struct Pump p;
	pump_start(&p, g);
	CHECK(wait_counter(g, 20, 8000), "no progress");

	double fps = measure_fps(g, 2000);
	printf("  1.00x -> %.1f fps\n", fps);
	CHECK(near(fps, BASE_FPS, 0.08), "1x: %.1f fps, want ~%.1f", fps, BASE_FPS);
	CHECK(atomic_load(&p.realFrames) > 20000, "no audio produced at 1x (%ld frames)", atomic_load(&p.realFrames));

	const float speeds[] = {0.5f, 2.0f, 3.0f, 4.0f, 8.0f};
	size_t i;
	for (i = 0; i < sizeof(speeds) / sizeof(speeds[0]); ++i) {
		gbab_set_speed(g, speeds[i]);
		CHECK(gbab_get_speed(g) == speeds[i], "get_speed after set");
		sleep_ms(500);
		fps = measure_fps(g, 2000);
		printf("  %.2fx -> %.1f fps (target %.1f)\n", speeds[i], fps, BASE_FPS * speeds[i]);
		CHECK(near(fps, BASE_FPS * speeds[i], 0.10), "%.2fx: %.1f fps, want ~%.1f", speeds[i], fps, BASE_FPS * speeds[i]);
	}

	/* muted while fast-forwarding, audible again afterwards */
	gbab_set_speed(g, 4.0f);
	int16_t buf[1024];
	memset(buf, 0x55, sizeof(buf));
	sleep_ms(200);
	long before = atomic_load(&p.realFrames);
	sleep_ms(500);
	CHECK(atomic_load(&p.realFrames) == before, "audio should report 0 real frames while muted at 4x");
	gbab_set_mute_when_ff(g, 0);
	sleep_ms(300);
	before = atomic_load(&p.realFrames);
	sleep_ms(500);
	CHECK(atomic_load(&p.realFrames) > before, "audio should play (sped up) when mute-on-FF is off");
	gbab_set_mute_when_ff(g, 1);

	gbab_set_speed(g, 0.f); /* unlimited */
	CHECK(gbab_get_speed(g) == 0.f, "unlimited");
	sleep_ms(400);
	fps = measure_fps(g, 1000);
	printf("  unlimited -> %.0f fps\n", fps);
	CHECK(fps > BASE_FPS * 8, "unlimited only %.0f fps", fps);

	gbab_set_speed(g, 100.f);
	CHECK(gbab_get_speed(g) == 32.f, "upper clamp: %.2f", gbab_get_speed(g));
	gbab_set_speed(g, 0.1f);
	CHECK(gbab_get_speed(g) == 0.25f, "lower clamp: %.2f", gbab_get_speed(g));

	gbab_set_speed(g, 1.0f);
	sleep_ms(500);
	fps = measure_fps(g, 2000);
	printf("  back to 1x -> %.1f fps\n", fps);
	CHECK(near(fps, BASE_FPS, 0.08), "back to 1x: %.1f fps", fps);

	/* the audio callback must work and return silence when nothing is running */
	pump_stop(&p);
	int16_t out[256];
	memset(out, 0x7F, sizeof(out));
	CHECK(gbab_audio_render(NULL, out, 128, 48000) == 0 && out[0] == 0 && out[255] == 0, "NULL handle -> silence");
	gbab_destroy(g);
}

static void test_savestates(void) {
	printf("[states] 10 slots, save + load, error handling\n");
	GBAB* g = make("states", 0);
	CHECK(wait_counter(g, 10, 5000), "no progress");

	char path[10][400];
	uint32_t counter[10], keys[10];
	int i;
	for (i = 0; i < GBAB_STATE_SLOTS; ++i) {
		snprintf(path[i], sizeof(path[i]), "%s/slot%d.ss", g_tmp, i);
		gbab_set_keys(g, (uint32_t) (i + 1));
		wait_frames(g, 4);
		gbab_set_paused(g, 1);
		counter[i] = gbab_read32(g, A_FRAME);
		keys[i] = gbab_read32(g, A_KEYS);
		CHECK(keys[i] == (uint32_t) (i + 1), "slot %d keys 0x%X", i, keys[i]);
		CHECK(gbab_state_save(g, path[i]) == GBAB_OK, "save slot %d", i);
		struct stat st;
		CHECK(stat(path[i], &st) == 0 && st.st_size > 100000, "slot %d file size %lld", i, (long long) st.st_size);
		gbab_set_paused(g, 0);
	}
	for (i = 1; i < GBAB_STATE_SLOTS; ++i) {
		CHECK(counter[i] > counter[i - 1], "counters must increase (%u, %u)", counter[i - 1], counter[i]);
	}

	/* load in a scrambled order: every slot must restore exactly its own moment */
	const int order[] = {9, 0, 5, 3, 7, 1, 8, 2, 6, 4};
	for (i = 0; i < GBAB_STATE_SLOTS; ++i) {
		int s = order[i];
		gbab_set_paused(g, 1);
		CHECK(gbab_state_load(g, path[s]) == GBAB_OK, "load slot %d", s);
		uint32_t c = gbab_read32(g, A_FRAME);
		uint32_t k = gbab_read32(g, A_KEYS);
		CHECK(c == counter[s], "slot %d restored counter %u, want %u", s, c, counter[s]);
		CHECK(k == keys[s], "slot %d restored keys 0x%X, want 0x%X", s, k, keys[s]);
		gbab_set_paused(g, 0);
		CHECK(wait_counter(g, counter[s] + 2, 5000), "slot %d: did not keep running after load", s);
	}

	/* error handling must leave the emulator running */
	CHECK(gbab_state_load(g, "/nonexistent/state") == GBAB_ERR_IO, "missing state file");
	char junk[400];
	snprintf(junk, sizeof(junk), "%s/junk.ss", g_tmp);
	FILE* f = fopen(junk, "wb");
	char garbage[4096];
	memset(garbage, 0xAB, sizeof(garbage));
	fwrite(garbage, 1, sizeof(garbage), f);
	fclose(f);
	CHECK(gbab_state_load(g, junk) == GBAB_ERR_STATE, "garbage state must be rejected");
	CHECK(gbab_state_save(g, "/nonexistent/dir/x.ss") == GBAB_ERR_IO, "unwritable path");
	CHECK(gbab_state_save(g, NULL) == GBAB_ERR_ARG, "NULL path");
	uint32_t c = gbab_read32(g, A_FRAME);
	CHECK(wait_counter(g, c + 5, 5000), "emulator stopped after failed state operations");

	/* the cheat/memory state of a state load must not leave the thread paused */
	CHECK(!gbab_is_paused(g), "must not be paused");
	gbab_destroy(g);
}

static void test_cheats(void) {
	printf("[cheats] add / enable / disable / remove / invalid\n");
	GBAB* g = make("cheats", 0);
	CHECK(wait_counter(g, 10, 5000), "no progress");

	CHECK(gbab_read8(g, IW + 0x40) == 0, "scratch byte (0x40) starts at 0");
	int id8 = gbab_cheat_add(g, "byte", "03000040:5A", GBAB_CHEAT_VBA, 1);
	CHECK(id8 >= 0, "add 8-bit: %d", id8);
	int idMulti = gbab_cheat_add(g, "multi", "03000042:BEEF\n03000044:DEADBEEF", GBAB_CHEAT_AUTO, 1);
	CHECK(idMulti >= 0, "add multi-line autodetect: %d", idMulti);
	wait_frames(g, 4);
	CHECK(gbab_read8(g, IW + 0x40) == 0x5A, "8-bit cheat: 0x%X", gbab_read8(g, IW + 0x40));
	CHECK(gbab_read16(g, IW + 0x42) == 0xBEEF, "16-bit cheat: 0x%X", gbab_read16(g, IW + 0x42));
	CHECK(gbab_read32(g, IW + 0x44) == 0xDEADBEEFu, "32-bit cheat: 0x%X", gbab_read32(g, IW + 0x44));

	/* the ROM adds 1 to a timer every frame; this cheat rewrites it to 0x80 each
	 * frame, so the copy the ROM makes right after incrementing reads 0x81. */
	int idTimer = gbab_cheat_add(g, "timer", "03000010:80", GBAB_CHEAT_VBA, 1);
	CHECK(idTimer >= 0, "add timer cheat");
	int stable = 0, k;
	for (k = 0; k < 12; ++k) {
		wait_frames(g, 1);
		stable += gbab_read8(g, A_TIMER_COPY) == 0x81;
	}
	CHECK(stable >= 11, "timer pinned to 0x81 in only %d/12 samples", stable);

	CHECK(gbab_cheat_set_enabled(g, idTimer, 0) == GBAB_OK, "disable");
	wait_frames(g, 6);
	uint32_t v = gbab_read8(g, A_TIMER_COPY);
	CHECK(v != 0x81 && v > 0x81 && v < 0xB0, "after disable the timer should run free, got 0x%X", v);
	CHECK(gbab_cheat_set_enabled(g, idTimer, 1) == GBAB_OK, "re-enable");
	wait_frames(g, 4);
	stable = 0;
	for (k = 0; k < 8; ++k) {
		wait_frames(g, 1);
		stable += gbab_read8(g, A_TIMER_COPY) == 0x81;
	}
	CHECK(stable >= 7, "re-enabled timer pinned in only %d/8", stable);
	CHECK(gbab_cheat_remove(g, idTimer) == GBAB_OK, "remove");
	wait_frames(g, 6);
	v = gbab_read8(g, A_TIMER_COPY);
	CHECK(v != 0x81, "after remove the timer should run free, got 0x%X", v);
	CHECK(gbab_cheat_remove(g, idTimer) == GBAB_ERR_ARG, "double remove");
	CHECK(gbab_cheat_set_enabled(g, 9999, 1) == GBAB_ERR_ARG, "bad id");

	/* invalid / empty codes are rejected and leave nothing behind */
	CHECK(gbab_cheat_add(g, "bad", "ZZZZZZZZ", GBAB_CHEAT_AUTO, 1) < 0, "garbage code");
	CHECK(gbab_cheat_add(g, "bad2", "03000040:5", GBAB_CHEAT_VBA, 1) < 0, "odd digit count");
	CHECK(gbab_cheat_add(g, "empty", "   \n ", GBAB_CHEAT_AUTO, 1) < 0, "blank code");
	CHECK(gbab_cheat_add(g, "half", "03000050:11\nQQQQ", GBAB_CHEAT_AUTO, 1) < 0, "one good line, one bad: whole cheat rejected");
	wait_frames(g, 4);
	CHECK(gbab_read8(g, IW + 0x50) != 0x11, "rejected cheat must not have been applied");

	/* disabled-on-add */
	int idOff = gbab_cheat_add(g, "off", "03000054:77", GBAB_CHEAT_VBA, 0);
	CHECK(idOff >= 0, "add disabled");
	wait_frames(g, 4);
	CHECK(gbab_read8(g, IW + 0x54) == 0, "disabled cheat must not apply");
	CHECK(gbab_cheat_set_enabled(g, idOff, 1) == GBAB_OK, "enable later");
	wait_frames(g, 4);
	CHECK(gbab_read8(g, IW + 0x54) == 0x77, "enabled cheat applies: 0x%X", gbab_read8(g, IW + 0x54));

	gbab_cheat_clear(g);
	CHECK(gbab_cheat_set_enabled(g, id8, 1) == GBAB_ERR_ARG, "ids invalid after clear");

	/* cheats survive pause/resume and a reset keeps the device usable */
	int idAgain = gbab_cheat_add(g, "again", "03000058:42", GBAB_CHEAT_VBA, 1);
	CHECK(idAgain >= 0, "add after clear");
	gbab_set_paused(g, 1);
	gbab_set_paused(g, 0);
	wait_frames(g, 4);
	CHECK(gbab_read8(g, IW + 0x58) == 0x42, "cheat after pause/resume");
	gbab_destroy(g); /* destroys with an active cheat: must not crash or leak */
}

/* The ROM logs every word it gets from its peer. Returns the count. */
static uint32_t read_log(GBAB* g, uint16_t* out, uint32_t max) { /* max <= 256 */
	/* The ROM keeps a ring of 256 words indexed by (count & 0xFF): return the
	 * last `max` ones, oldest first. */
	uint32_t count = gbab_read32(g, A_COUNT);
	uint32_t n = count > max ? max : count;
	uint32_t i;
	for (i = 0; i < n; ++i) {
		uint32_t index = (count - n + i) & 0xFF;
		out[i] = (uint16_t) gbab_read16(g, A_LOG + 2 * index);
	}
	return n;
}

/* Words must come with the expected high nibble, never go backwards (mod 256)
 * and never jump more than maxStep. strict = never repeat either. */
static void check_log(const char* who, const uint16_t* log, uint32_t n, unsigned nibble, int maxStep, bool strict) {
	uint32_t i;
	int bad = 0, dup = 0, jump = 0, back = 0;
	for (i = 0; i < n; ++i) {
		if ((log[i] >> 12) != nibble) {
			++bad;
		}
		if (i) {
			int d = ((int) (log[i] & 0xFF) - (int) (log[i - 1] & 0xFF)) & 0xFF;
			if (d == 0) {
				++dup;
			} else if (d > maxStep && d < 128) {
				++jump;
			} else if (d >= 128) {
				++back;
			}
		}
	}
	CHECK(bad == 0, "%s: %d words with wrong sender nibble (first 0x%04X)", who, bad, n ? log[0] : 0);
	CHECK(back == 0, "%s: %d words went backwards (reordering)", who, back);
	if (back || jump) {
		for (i = 1; i < n; ++i) {
			int d = ((int) (log[i] & 0xFF) - (int) (log[i - 1] & 0xFF)) & 0xFF;
			if (d >= 128 || (d > maxStep && d < 128)) {
				uint32_t k;
				printf("    at %u:", i);
				for (k = i > 4 ? i - 4 : 0; k < n && k < i + 4; ++k) {
					printf(" %04X", log[k]);
				}
				printf("\n");
			}
		}
	}
	CHECK(jump == 0, "%s: %d jumps larger than %d (loss)", who, jump, maxStep);
	if (strict) {
		CHECK(dup == 0, "%s: %d duplicated words", who, dup);
	}
}

/* Presses `keys` on every game for a few frames, then releases. */
static void tap(GBAB* a, GBAB* b, uint32_t keys) {
	if (a) {
		gbab_set_keys(a, keys);
	}
	if (b) {
		gbab_set_keys(b, keys);
	}
	if (a) {
		wait_frames(a, 5);
	}
	if (b) {
		wait_frames(b, 5);
	}
	if (a) {
		gbab_set_keys(a, 0);
	}
	if (b) {
		gbab_set_keys(b, 0);
	}
	if (a) {
		wait_frames(a, 3);
	}
	if (b) {
		wait_frames(b, 3);
	}
}

static void test_local_link(void) {
	printf("[local link] two games in one process (lockstep)\n");
	GBAB* a = make("link_a", 1);
	GBAB* b = make("link_b", 0);
	struct Pump pa;
	pump_start(&pa, a);
	CHECK(wait_counter(a, 20, 8000) && wait_counter(b, 20, 8000), "no progress before link");

	/* a game that is already in multi-play mode (real games sit in it even in the overworld)
	 * is adopted: connecting first and entering the room afterwards must work */
	tap(NULL, b, GBAB_KEY_SELECT);
	CHECK(gbab_read32(b, A_LINKFLAG) == 1, "B entered link mode");

	CHECK(gbab_link_local(a, a) == GBAB_ERR_STATE, "self link refused");
	CHECK(gbab_link_local(a, b) == GBAB_OK, "link_local");
	CHECK(gbab_link_status(a) == GBAB_LINK_LOCAL && gbab_link_status(b) == GBAB_LINK_LOCAL, "status LOCAL");
	CHECK(gbab_link_local(a, b) == GBAB_ERR_STATE, "double link refused");
	CHECK(gbab_state_save(a, "/tmp/should_not_exist.ss") == GBAB_ERR_STATE, "save state refused while linked");

	/* both players walk into the cable club (serial-interrupt driven, like the games) */
	tap(a, NULL, LINK_POLL);
	CHECK(gbab_read32(a, A_LINKFLAG) == 1 && gbab_read32(b, A_LINKFLAG) == 1, "both in poll link mode (B was already in it when linked)");
	int64_t deadline = now_ms() + 10000;
	while (now_ms() < deadline && (gbab_read32(a, A_COUNT) < 30 || gbab_read32(b, A_COUNT) < 30)) {
		sleep_ms(20);
	}
	uint32_t ca = gbab_read32(a, A_COUNT), cb = gbab_read32(b, A_COUNT);
	printf("  exchanges: A(master)=%u B(slave)=%u\n", ca, cb);
	CHECK(ca >= 30 && cb >= 30, "exchange counts A=%u B=%u", ca, cb);

	uint32_t sa = gbab_read16(a, A_SIOCNT), sb = gbab_read16(b, A_SIOCNT);
	CHECK((sa & 0xC) == 0x8, "A is master: SIOCNT 0x%04X (want SD=1, SI=0)", sa);
	CHECK((sb & 0x4) && ((sb >> 4) & 3) == 1, "B is slave id 1: SIOCNT 0x%04X", sb);

	double fa = measure_fps(a, 1500), fb = measure_fps(b, 1500);
	printf("  linked speed: A %.1f fps, B %.1f fps\n", fa, fb);
	CHECK(near(fa, BASE_FPS, 0.10), "A (audio paced) %.1f fps", fa);
	CHECK(near(fb, BASE_FPS, 0.12), "B must be bound to A's pace, got %.1f fps", fb);

	/* fast forward the pair */
	gbab_set_speed(a, 3.0f);
	sleep_ms(600);
	fa = measure_fps(a, 1500);
	fb = measure_fps(b, 1500);
	printf("  3x linked: A %.1f fps, B %.1f fps\n", fa, fb);
	CHECK(near(fa, BASE_FPS * 3, 0.12), "3x linked A %.1f", fa);
	gbab_set_speed(a, 1.0f);
	sleep_ms(400);

	/* swap which one owns the audio clock (what the UI does when it switches screens) */
	pump_stop(&pa);
	gbab_set_audio_active(a, 0);
	gbab_set_audio_active(b, 1);
	struct Pump pb;
	pump_start(&pb, b);
	sleep_ms(600);
	fa = measure_fps(a, 1500);
	fb = measure_fps(b, 1500);
	printf("  after audio swap: A %.1f fps, B %.1f fps\n", fa, fb);
	CHECK(near(fb, BASE_FPS, 0.10), "B now audio paced %.1f", fb);
	CHECK(near(fa, BASE_FPS, 0.12), "A bound to B %.1f", fa);

	uint16_t log[256];
	uint32_t n = read_log(b, log, 200);
	check_log("B (slave) log of master words", log, n, 0xA, 1, true);
	n = read_log(a, log, 200);
	check_log("A (master) log of slave words", log, n, 0xB, 1, true);

	gbab_unlink_local(a, b);
	CHECK(gbab_link_status(a) == GBAB_LINK_NONE && gbab_link_status(b) == GBAB_LINK_NONE, "status NONE after unlink");
	uint32_t fa0 = gbab_frame_count(a), fb0 = gbab_frame_count(b);
	sleep_ms(600);
	CHECK(gbab_frame_count(a) > fa0 + 10 && gbab_frame_count(b) > fb0 + 10, "both keep running after unlink");
	uint32_t before = gbab_read32(a, A_COUNT);
	sleep_ms(400);
	CHECK(gbab_read32(a, A_COUNT) == before, "no exchanges after unlink");
	CHECK(gbab_state_save(a, "/tmp/gbab_after_unlink.ss") == GBAB_OK, "save state works again after unlink");
	remove("/tmp/gbab_after_unlink.ss");

	/* link again: the games are still in the cable club, so they must leave it first */
	CHECK(gbab_link_local(a, b) == GBAB_OK, "relink while both are still in multi-play mode");
	deadline = now_ms() + 8000;
	while (now_ms() < deadline && (gbab_read32(a, A_COUNT) < 20 || gbab_read32(b, A_COUNT) < 20)) {
		sleep_ms(20);
	}
	CHECK(gbab_read32(a, A_COUNT) >= 20 && gbab_read32(b, A_COUNT) >= 20,
	      "exchanges resume after relink: A=%u B=%u", gbab_read32(a, A_COUNT), gbab_read32(b, A_COUNT));

	/* destroying a linked game must not hang or crash */
	pump_stop(&pb);
	gbab_destroy(b);
	CHECK(gbab_link_status(a) == GBAB_LINK_NONE, "partner destroyed: A unlinked");
	CHECK(wait_counter(a, gbab_read32(a, A_FRAME) + 5, 8000), "A survives partner destruction");
	gbab_destroy(a);
}

/* Switching which player is on screen (and audio-paced) many times while linked, the way the
 * app does it: old player off the audio clock, audio source switched, new player on it. */
static void test_swap_stress(void) {
	printf("[swap] switching the audio-paced player while linked\n");
	GBAB* a = make("swap_a", 1);
	GBAB* b = make("swap_b", 0);
	struct Pump p;
	pump_start(&p, a);
	CHECK(wait_counter(a, 20, 8000) && wait_counter(b, 20, 8000), "no progress before link");
	CHECK(gbab_link_local(a, b) == GBAB_OK, "link_local");
	/* linked but neither game in multi-play mode yet (still in the overworld): the unpaced partner
	 * must already be held to the paced player's clock */
	{
		sleep_ms(300);
		double pa = measure_fps(a, 1500), pb = measure_fps(b, 1500);
		printf("  linked, not in multi-play mode yet: A %.1f fps, B %.1f fps\n", pa, pb);
		CHECK(near(pa, BASE_FPS, 0.10) && near(pb, BASE_FPS, 0.12), "partner bound to the paced player before multi-play A=%.1f B=%.1f", pa, pb);
	}
	tap(a, b, LINK_IRQ);
	int64_t deadline = now_ms() + 10000;
	while (now_ms() < deadline && (gbab_read32(a, A_COUNT) < 20 || gbab_read32(b, A_COUNT) < 20)) {
		sleep_ms(20);
	}
	CHECK(gbab_read32(a, A_COUNT) >= 20 && gbab_read32(b, A_COUNT) >= 20, "exchanges before swapping");

	GBAB* cur = a;
	GBAB* other = b;
	int i;
	for (i = 0; i < 60; ++i) {
		gbab_set_audio_active(cur, 0);
		p.g = other;
		gbab_set_audio_active(other, 1);
		GBAB* t = cur;
		cur = other;
		other = t;
		sleep_ms(5 + (i % 6) * 35);
	}
	uint32_t ca = gbab_read32(a, A_COUNT), cb = gbab_read32(b, A_COUNT);
	sleep_ms(500);
	CHECK(gbab_read32(a, A_COUNT) > ca + 5 && gbab_read32(b, A_COUNT) > cb + 5, "link keeps exchanging after 60 swaps");
	double fa = measure_fps(a, 1500), fb = measure_fps(b, 1500);
	printf("  after 60 swaps: A %.1f fps, B %.1f fps\n", fa, fb);
	CHECK(near(fa, BASE_FPS, 0.12) && near(fb, BASE_FPS, 0.12), "still real-time paced A=%.1f B=%.1f", fa, fb);

	uint16_t log[256];
	uint32_t n = read_log(b, log, 200);
	check_log("B (slave) log of master words", log, n, 0xA, 1, true);
	n = read_log(a, log, 200);
	check_log("A (master) log of slave words", log, n, 0xB, 1, true);

	/* the app pauses both players (menu open, app inactive) and resumes them, in either order */
	{
		int round;
		for (round = 0; round < 6; ++round) {
			GBAB* first = (round & 1) ? b : a;
			GBAB* second = (round & 1) ? a : b;
			gbab_set_paused(first, 1);
			gbab_set_paused(second, 1);
			sleep_ms(250);
			uint32_t pa = gbab_frame_count(a), pb = gbab_frame_count(b);
			sleep_ms(300);
			CHECK(gbab_frame_count(a) <= pa + 1 && gbab_frame_count(b) <= pb + 1,
			      "both paused (round %d: A %u->%u B %u->%u)", round, pa, gbab_frame_count(a), pb, gbab_frame_count(b));
			gbab_set_paused(second, 0);
			gbab_set_paused(first, 0);
			sleep_ms(400);
			pa = gbab_frame_count(a);
			pb = gbab_frame_count(b);
			sleep_ms(400);
			CHECK(gbab_frame_count(a) > pa + 10 && gbab_frame_count(b) > pb + 10,
			      "both run again (round %d: A %u->%u B %u->%u)", round, pa, gbab_frame_count(a), pb, gbab_frame_count(b));
		}
		/* swap the audio clock while paused, then resume */
		gbab_set_paused(a, 1);
		gbab_set_paused(b, 1);
		gbab_set_audio_active(cur, 0);
		p.g = other;
		gbab_set_audio_active(other, 1);
		GBAB* t = cur;
		cur = other;
		other = t;
		sleep_ms(200);
		gbab_set_paused(a, 0);
		gbab_set_paused(b, 0);
		sleep_ms(500);
		uint32_t pa = gbab_frame_count(a), pb = gbab_frame_count(b);
		sleep_ms(400);
		CHECK(gbab_frame_count(a) > pa + 10 && gbab_frame_count(b) > pb + 10, "run after swapping while paused");
	}

	/* a soft reset (manual, then by the key chord) of one player in the middle of the link must not hang
	 * (the frame counter restarts at 0 after a reset, so progress is measured over a later interval) */
	{
		uint32_t rc = gbab_reset_count(cur);
		gbab_reset(cur);
		CHECK(gbab_reset_count(cur) == rc + 1, "manual reset counted while linked");
		sleep_ms(500);
		uint32_t fo = gbab_frame_count(other), fc = gbab_frame_count(cur);
		sleep_ms(500);
		CHECK(gbab_frame_count(cur) > fc + 10 && gbab_frame_count(other) > fo + 10,
		      "both run after reset while linked (cur %u->%u other %u->%u)", fc, gbab_frame_count(cur), fo,
		      gbab_frame_count(other));
		gbab_set_keys(cur, CHORD);
		sleep_ms(1400);
		gbab_set_keys(cur, 0);
		CHECK(gbab_reset_count(cur) == rc + 2, "chord reset while linked (count %u)", gbab_reset_count(cur));
		sleep_ms(500);
		fo = gbab_frame_count(other);
		fc = gbab_frame_count(cur);
		sleep_ms(500);
		CHECK(gbab_frame_count(cur) > fc + 10 && gbab_frame_count(other) > fo + 10,
		      "both run after chord reset while linked (cur %u->%u other %u->%u)", fc, gbab_frame_count(cur), fo,
		      gbab_frame_count(other));
	}

	/* leave the link while the paced player is the partner: both must carry on */
	gbab_unlink_local(a, b);
	uint32_t fa0 = gbab_frame_count(a), fb0 = gbab_frame_count(b);
	sleep_ms(600);
	CHECK(gbab_frame_count(a) > fa0 + 10 && gbab_frame_count(b) > fb0 + 10, "both keep running after unlink");
	pump_stop(&p);
	gbab_destroy(a);
	gbab_destroy(b);
}

/* The app's resume point (auto.ss) is only loaded when the .sav on disk is byte-identical to the
 * one that was current when the point was written. That relies on: closing the core, opening it
 * again and loading the resume point never changing the file by themselves. */
static long slurp(const char* path, unsigned char* buf, long cap) {
	FILE* f = fopen(path, "rb");
	if (!f) {
		return -1;
	}
	long n = (long) fread(buf, 1, (size_t) cap, f);
	fclose(f);
	return n;
}

static void test_resume_invariants(void) {
	printf("[resume] the .sav is stable across close / reopen / resume-point load\n");
	static unsigned char ref[0x20000], cur[0x20000];
	char save[400], state[400];
	snprintf(save, sizeof(save), "%s/resume.sav", g_tmp);
	snprintf(state, sizeof(state), "%s/auto.ss", g_tmp);

	GBAB* g = gbab_create();
	CHECK(gbab_load_rom(g, g_rom, save, NULL) == GBAB_OK, "load");
	gbab_set_audio_active(g, 0);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	CHECK(wait_counter(g, 20, 8000), "no progress");
	tap(g, NULL, GBAB_KEY_R); /* the game "saves": SRAM[0]=A5, SRAM[1]=5A */
	CHECK(gbab_read8(g, SRAM) == 0xA5, "game saved");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush");
	CHECK(gbab_state_save(g, state) == GBAB_OK, "resume point written");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush after the state");
	long n1 = slurp(save, ref, sizeof(ref));
	CHECK(n1 >= 0x8000 && ref[0] == 0xA5 && ref[1] == 0x5A, "file holds the progress (%ld bytes)", n1);
	gbab_destroy(g);
	long n2 = slurp(save, cur, sizeof(cur));
	CHECK(n2 == n1 && memcmp(ref, cur, (size_t) n1) == 0, "destroy leaves the .sav untouched (%ld vs %ld)", n2, n1);

	g = gbab_create();
	CHECK(gbab_load_rom(g, g_rom, save, NULL) == GBAB_OK, "reopen");
	n2 = slurp(save, cur, sizeof(cur));
	CHECK(n2 == n1 && memcmp(ref, cur, (size_t) n1) == 0, "loading the ROM leaves the .sav untouched");
	gbab_set_audio_active(g, 0);
	CHECK(gbab_start(g) == GBAB_OK, "start again");
	CHECK(gbab_state_load(g, state) == GBAB_OK, "resume point loads");
	CHECK(gbab_read8(g, SRAM) == 0xA5 && gbab_read8(g, SRAM + 1) == 0x5A, "game sees the saved progress after resuming");
	uint32_t f = gbab_read32(g, A_FRAME);
	CHECK(wait_counter(g, f + 20, 5000), "keeps running after resume");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush after resume");
	n2 = slurp(save, cur, sizeof(cur));
	CHECK(n2 == n1 && memcmp(ref, cur, (size_t) n1) == 0, "resume leaves the .sav identical (so the signature still matches)");

	/* ...whereas an in-game save after the point changes it: the signature then differs and the
	 * app starts from the save instead of the (older) resume point */
	gbab_destroy(g);
	g = gbab_create();
	CHECK(gbab_load_rom(g, g_rom, save, NULL) == GBAB_OK, "reopen for a normal boot");
	gbab_set_audio_active(g, 0);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	CHECK(wait_counter(g, 20, 8000), "no progress");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush");
	n2 = slurp(save, cur, sizeof(cur));
	CHECK(n2 == n1 && memcmp(ref, cur, (size_t) n1) != 0, "a normal boot writes the save (boot counter), the signature would differ");
	gbab_destroy(g);
}

/* ---- in-process transport with configurable one-way latency ---- */

struct Msg {
	int64_t due;
	uint8_t data[8];
	struct Msg* next;
};

struct Pipe {
	GBAB* dst;
	int latencyMs;
	int jitterMs;       /* +- random extra delay (delivery stays in order, like TCP) */
	int stallEveryMs;   /* every so often the pipe holds everything for stallMs (a TCP hiccup) */
	int stallMs;
	int64_t lastDue, nextStall;
	unsigned rng;
	volatile int drop; /* blackhole */
	pthread_t th;
	pthread_mutex_t mu;
	pthread_cond_t cv;
	struct Msg *head, *tail;
	volatile int run;
	atomic_long sent;
};

static void pipe_send(void* ctx, const uint8_t* data, size_t len) {
	struct Pipe* p = ctx;
	atomic_fetch_add(&p->sent, 1);
	if (p->drop || len != 8) {
		return;
	}
	if (p->latencyMs == 0 && p->jitterMs == 0 && p->stallMs == 0) {
		gbab_link_net_receive(p->dst, data, len); /* synchronous: exercises re-entrancy */
		return;
	}
	struct Msg* m = calloc(1, sizeof(*m));
	pthread_mutex_lock(&p->mu);
	int64_t now = now_ms();
	int64_t due = now + p->latencyMs;
	if (p->jitterMs > 0) {
		p->rng = p->rng * 1664525u + 1013904223u;
		due += (int) ((p->rng >> 16) % (unsigned) (2 * p->jitterMs + 1)) - p->jitterMs;
	}
	if (p->stallMs > 0 && now >= p->nextStall) {
		due += p->stallMs;
		p->nextStall = now + p->stallEveryMs;
	}
	if (due < p->lastDue) {
		due = p->lastDue; /* in order */
	}
	p->lastDue = due;
	m->due = due;
	memcpy(m->data, data, 8);
	if (p->tail) {
		p->tail->next = m;
	} else {
		p->head = m;
	}
	p->tail = m;
	pthread_cond_signal(&p->cv);
	pthread_mutex_unlock(&p->mu);
}

static void* pipe_main(void* a) {
	struct Pipe* p = a;
	pthread_mutex_lock(&p->mu);
	while (p->run) {
		if (!p->head) {
			pthread_cond_wait(&p->cv, &p->mu);
			continue;
		}
		int64_t wait = p->head->due - now_ms();
		if (wait > 0) {
			pthread_mutex_unlock(&p->mu);
			sleep_ms((int) wait);
			pthread_mutex_lock(&p->mu);
			continue;
		}
		struct Msg* m = p->head;
		p->head = m->next;
		if (!p->head) {
			p->tail = NULL;
		}
		pthread_mutex_unlock(&p->mu);
		if (!p->drop) {
			gbab_link_net_receive(p->dst, m->data, 8);
		}
		free(m);
		pthread_mutex_lock(&p->mu);
	}
	pthread_mutex_unlock(&p->mu);
	return NULL;
}

static void pipe_init(struct Pipe* p, GBAB* dst, int latency) {
	memset(p, 0, sizeof(*p));
	p->dst = dst;
	p->latencyMs = latency;
	p->rng = 12345u + (unsigned) latency;
	pthread_mutex_init(&p->mu, NULL);
	pthread_cond_init(&p->cv, NULL);
	p->run = 1;
	pthread_create(&p->th, NULL, pipe_main, p);
}

static void pipe_close(struct Pipe* p) {
	pthread_mutex_lock(&p->mu);
	p->run = 0;
	pthread_cond_signal(&p->cv);
	pthread_mutex_unlock(&p->mu);
	pthread_join(p->th, NULL);
	while (p->head) {
		struct Msg* m = p->head;
		p->head = m->next;
		free(m);
	}
}

static int g_jitterMs, g_stallEveryMs, g_stallMs;
static int g_stallFirstMs;   /* delay of the first stall, counted from attaching (0 = at once) */
static bool g_wan;           /* internet-like case: judge by the link contract, not by a LAN's word counts */
static bool g_expectDrops;   /* overload case: words may be lost, but only reported ones */

static void run_net_case(const char* label, int latencyMs, int waitMs, bool premode, uint32_t linkKey) {
	bool irq = linkKey == LINK_IRQ;
	printf("[net link] %s (one-way latency %d ms +-%d, stall %d ms every %d ms, master wait %d ms, %s, %s)\n", label, latencyMs,
	       g_jitterMs, g_stallMs, g_stallEveryMs, waitMs,
	       premode ? "already in cable club when connecting" : "cable club entered after connecting",
	       irq ? "serial interrupts" : "polling");
	char tagA[32], tagB[32];
	snprintf(tagA, sizeof(tagA), "net_a_%d_%d_%d", latencyMs, premode, irq);
	snprintf(tagB, sizeof(tagB), "net_b_%d_%d_%d", latencyMs, premode, irq);
	GBAB* a = make(tagA, 1);
	GBAB* b = make(tagB, 1);
	struct Pump pa, pb;
	pump_start(&pa, a);
	pump_start(&pb, b);
	CHECK(wait_counter(a, 20, 8000) && wait_counter(b, 20, 8000), "no progress before link");
	if (premode) {
		tap(a, b, linkKey);
		CHECK(gbab_read32(a, A_LINKFLAG) != 0 && gbab_read32(b, A_LINKFLAG) != 0, "both in link mode before attaching");
	}

	struct Pipe ab, ba; /* ab: A -> B */
	pipe_init(&ab, b, latencyMs);
	pipe_init(&ba, a, latencyMs);
	ab.jitterMs = ba.jitterMs = g_jitterMs;
	ab.stallEveryMs = ba.stallEveryMs = g_stallEveryMs;
	ab.stallMs = ba.stallMs = g_stallMs;
	int64_t tAttach = now_ms();
	ab.nextStall = ba.nextStall = tAttach + g_stallFirstMs;

	CHECK(gbab_link_net_attach(a, 0, pipe_send, &ab) == GBAB_OK, "attach master");
	CHECK(gbab_link_net_attach(b, 1, pipe_send, &ba) == GBAB_OK, "attach slave");
	CHECK(gbab_link_net_attach(a, 0, pipe_send, &ab) == GBAB_ERR_STATE, "double attach refused");
	CHECK(gbab_link_local(a, b) == GBAB_ERR_STATE, "local link refused while net-linked");
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_WAITING, "waiting before hello: %d", gbab_link_status(a));
	gbab_link_net_set_wait_ms(a, waitMs);

	gbab_link_net_hello(a);
	gbab_link_net_hello(b);
	int64_t end = now_ms() + 3000 + 4 * latencyMs;
	while (now_ms() < end && (gbab_link_status(a) != GBAB_LINK_NET_CONNECTED || gbab_link_status(b) != GBAB_LINK_NET_CONNECTED)) {
		sleep_ms(5);
	}
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_CONNECTED, "A connected: %d", gbab_link_status(a));
	CHECK(gbab_link_status(b) == GBAB_LINK_NET_CONNECTED, "B connected: %d", gbab_link_status(b));
	if (!premode) {
		tap(a, b, linkKey);
	}
	uint32_t fa0 = gbab_read32(a, A_FRAME), fb0 = gbab_read32(b, A_FRAME);
	uint32_t ca0 = gbab_read32(a, A_COUNT), cb0 = gbab_read32(b, A_COUNT);

	sleep_ms(3500);
	uint32_t ca = gbab_read32(a, A_COUNT) - ca0, cb = gbab_read32(b, A_COUNT) - cb0;
	uint32_t fa = gbab_read32(a, A_FRAME) - fa0, fb = gbab_read32(b, A_FRAME) - fb0;
	printf("  in %u/%u frames: master got %u slave words, slave got %u master words\n", fa, fb, ca, cb);
	gbab_net_stats stA, stB;
	CHECK(gbab_link_net_stats(a, &stA) == 1 && gbab_link_net_stats(b, &stB) == 1, "net stats available while linked");
	printf("  master: %u transfers, %u slave words, %u silent, %u dropped, %u unanswered, rtt %d ms, backlog %d (max %d)\n",
	       stA.requests, stA.answers, stA.silent, stA.dropped, stA.unanswered, stA.rtt_ms, stA.backlog, stA.max_backlog);
	printf("  slave:  %u requests, %u answers, %u dropped, backlog %d (max %d)\n", stB.requests, stB.answers, stB.dropped,
	       stB.backlog, stB.max_backlog);
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_CONNECTED && gbab_link_status(b) == GBAB_LINK_NET_CONNECTED,
	      "still connected after the run");
	CHECK(stA.requests > 0 && stB.requests > 0, "traffic was counted");
	if (latencyMs > 0) {
		/* the round trip the master measured must match what the pipe imposes (in-order delivery
		 * lets jitter and stalls add to it, never subtract) */
		int lo = (int) (2 * latencyMs * 0.9) - 4;
		int hi = 2 * latencyMs + 4 * g_jitterMs + 2 * g_stallMs + 60;
		CHECK(stA.rtt_ms >= lo && stA.rtt_ms <= hi, "measured round trip %d ms, expected %d..%d", stA.rtt_ms, lo, hi);
	}
	if (g_expectDrops) {
		CHECK(stA.dropped + stB.dropped > 0, "an overload beyond the queues is reported (dropped=%u+%u)", stA.dropped, stB.dropped);
	} else {
		CHECK(stA.dropped == 0 && stB.dropped == 0, "no word lost to a full queue (dropped=%u+%u)", stA.dropped, stB.dropped);
		CHECK(stA.unanswered == 0, "the slave answered every transfer (%u skipped)", stA.unanswered);
	}
	int sampleGap = 3; /* most a polling-free ROM can skip between two sampled words of the other side */
	if (g_wan) {
		/* On a slow link the slave's word reaches the game one round trip late, and every delay the
		 * link adds shows up as transfers that complete without it (silent). Delay in frames: */
		int64_t runMs = now_ms() - tAttach;
		int stalls = g_stallEveryMs > 0 ? (int) (runMs / g_stallEveryMs) + 1 : 0;
		double delayFrames = (2.0 * latencyMs + 2.0 * g_jitterMs + 2.0 * g_stallMs * stalls) / 16.7;
		if (!g_expectDrops) {
			CHECK(stA.silent <= delayFrames + 8, "master got %u silent transfers, the delay explains at most %.0f", stA.silent,
			      delayFrames + 8);
			double oneWay = (latencyMs + g_jitterMs + (double) g_stallMs * stalls) / 16.7;
			CHECK(cb + oneWay + 8 >= fb, "slave saw only %u master words in %u frames (one-way delay %.0f frames)", cb, fb, oneWay);
		}
		/* The test ROM changes its word once per frame and the slave answers with whatever it holds when
		 * the request arrives. After a jitter spike or a stall the requests land in a burst: repeated
		 * words, then a gap of frames that were never sampled. That is not loss (see the counters). */
		sampleGap = (int) ((2 * g_jitterMs + g_stallMs) / 16.7) + 3;
	} else {
		/* Serial interrupts see every transfer. A ROM that polls once per frame can
		 * lose a word whenever two land in the same frame, so it only has to see about half. */
		unsigned pct = irq ? 90 : 40;
		CHECK(ca >= fa * pct / 100, "master saw only %u slave words in %u frames", ca, fa);
		CHECK(cb >= fb * pct / 100, "slave saw only %u master words in %u frames", cb, fb);
	}

	uint32_t sa = gbab_read16(a, A_SIOCNT), sb = gbab_read16(b, A_SIOCNT);
	CHECK((sa & 0xC) == 0x8, "A master bits: SIOCNT 0x%04X", sa);
	CHECK((sb & 0x4) && ((sb >> 4) & 3) == 1, "B slave bits: SIOCNT 0x%04X", sb);
	CHECK((sb & 0x8) != 0, "B ready bit: SIOCNT 0x%04X", sb);

	double fpsA = measure_fps(a, 2000), fpsB = measure_fps(b, 2000);
	printf("  speed: master %.1f fps, slave %.1f fps\n", fpsA, fpsB);
	CHECK(near(fpsA, BASE_FPS, 0.10), "master speed %.1f", fpsA);
	CHECK(near(fpsB, BASE_FPS, 0.10), "slave speed %.1f", fpsB);

	/* freeze the logs to look at them */
	gbab_set_paused(a, 1);
	gbab_set_paused(b, 1);
	uint16_t log[256];
	uint32_t n = read_log(b, log, 200);
	if (g_expectDrops) {
		/* words may be missing, but never reordered or from the wrong side */
		check_log("slave log of master words", log, n, 0xA, 255, false);
		n = read_log(a, log, 200);
		check_log("master log of slave words", log, n, 0xB, 255, false);
	} else {
		check_log("slave log of master words", log, n, 0xA, irq ? 1 : 3, true);
		n = read_log(a, log, 200);
		check_log("master log of slave words", log, n, 0xB, sampleGap, false);
	}
	gbab_set_paused(a, 0);
	gbab_set_paused(b, 0);

	CHECK(gbab_state_save(a, "/tmp/never.ss") == GBAB_ERR_STATE, "save state refused while linked");

	/* the peer vanishes without a goodbye: the master must not hang */
	ab.drop = 1;
	ba.drop = 1;
	int64_t t0 = now_ms();
	while (now_ms() - t0 < 6000 && gbab_link_status(a) == GBAB_LINK_NET_CONNECTED) {
		sleep_ms(20);
	}
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_LOST, "master notices the dead peer (status %d)", gbab_link_status(a));
	printf("  dead peer detected after %lld ms\n", (long long) (now_ms() - t0));
	double fpsDead = measure_fps(a, 1500);
	CHECK(near(fpsDead, BASE_FPS, 0.12), "master keeps full speed with a dead peer: %.1f", fpsDead);
	/* B is still waiting for requests that never come: it must run on */
	CHECK(near(measure_fps(b, 1500), BASE_FPS, 0.12), "slave keeps running with a dead peer");

	/* detach while everything is live, then reuse the games alone */
	gbab_link_net_detach(a);
	gbab_link_net_detach(b);
	CHECK(gbab_link_status(a) == GBAB_LINK_NONE && gbab_link_status(b) == GBAB_LINK_NONE, "detached");
	uint32_t sa2 = 0;
	wait_frames(a, 4);
	sa2 = gbab_read16(a, A_SIOCNT);
	CHECK((sa2 & 0x8) == 0, "ready bit cleared after detach: 0x%04X", sa2);
	CHECK(gbab_state_save(a, "/tmp/gbab_net_after.ss") == GBAB_OK, "save state works again after detach");
	remove("/tmp/gbab_net_after.ss");

	pump_stop(&pa);
	pump_stop(&pb);
	pipe_close(&ab);
	pipe_close(&ba);
	gbab_destroy(a);
	gbab_destroy(b);
}

static void test_net_link(void) {
	const char* only = getenv("NETCASE"); /* debugging aid: run a single case (0..3) */
	int want = only ? atoi(only) : -1;
	if (want < 0 || want == 0) {
		run_net_case("direct, synchronous transport", 0, 8, false, LINK_IRQ);
	}
	if (want < 0 || want == 1) {
		run_net_case("fast Wi-Fi", 3, 8, true, LINK_IRQ);
	}
	if (want < 0 || want == 2) {
		run_net_case("slow link (Bluetooth-like)", 18, 8, false, LINK_IRQ);
	}
	if (want < 0 || want == 3) {
		run_net_case("slow link (Bluetooth-like)", 18, 8, true, LINK_POLL);
	}
}

/* Internet-like conditions (a relay server in the middle): long delays, jitter and TCP stalls. */
static void test_net_wan(void) {
	const struct {
		const char* label;
		int latency, jitter, stallEvery, stallMs, stallFirst;
		bool overload;
	} cases[] = {
		{"internet, good (RTT ~80 ms)", 40, 8, 0, 0, 0, false},
		{"internet, average (RTT ~160 ms)", 80, 25, 0, 0, 0, false},
		{"internet, bad (RTT ~300 ms, stalls)", 150, 60, 2500, 400, 0, false},
		/* one 1.2 s hiccup: ~72 transfers pile up, more than the 64-entry queue holds */
		{"internet, overloaded (one 1.2 s stall)", 40, 10, 100000, 1200, 1500, true},
	};
	const char* only = getenv("NETCASE");
	int want = only ? atoi(only) : -1;
	for (int i = 0; i < 4; ++i) {
		if (want >= 0 && want != i) {
			continue;
		}
		g_jitterMs = cases[i].jitter;
		g_stallEveryMs = cases[i].stallEvery;
		g_stallMs = cases[i].stallMs;
		g_stallFirstMs = cases[i].stallFirst;
		g_expectDrops = cases[i].overload;
		g_wan = true;
		run_net_case(cases[i].label, cases[i].latency, 8, false, LINK_IRQ);
	}
	g_jitterMs = g_stallEveryMs = g_stallMs = g_stallFirstMs = 0;
	g_wan = g_expectDrops = false;
}

static void test_net_goodbye_and_destroy(void) {
	printf("[net link] goodbye, destroy while linked, wrong roles\n");
	GBAB* a = make("bye_a", 1);
	GBAB* b = make("bye_b", 1);
	struct Pump pa, pb;
	pump_start(&pa, a);
	pump_start(&pb, b);
	CHECK(wait_counter(a, 10, 8000) && wait_counter(b, 10, 8000), "no progress");
	struct Pipe ab, ba;
	pipe_init(&ab, b, 0);
	pipe_init(&ba, a, 0);
	gbab_link_net_attach(a, 0, pipe_send, &ab);
	gbab_link_net_attach(b, 1, pipe_send, &ba);
	gbab_link_net_hello(a);
	gbab_link_net_hello(b);
	sleep_ms(800);
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_CONNECTED, "connected");
	tap(a, b, LINK_IRQ);
	sleep_ms(500);
	CHECK(gbab_read32(a, A_COUNT) > 5, "exchanging before B leaves: %u", gbab_read32(a, A_COUNT));

	/* B goes away politely: A must learn it at once (BYE) */
	gbab_link_net_detach(b);
	sleep_ms(200);
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_LOST, "A sees BYE: %d", gbab_link_status(a));
	CHECK(near(measure_fps(a, 1200), BASE_FPS, 0.12), "A runs at full speed after BYE");

	/* destroy with the link still attached on A */
	pump_stop(&pa);
	pump_stop(&pb);
	gbab_destroy(a);
	gbab_destroy(b);
	pipe_close(&ab);
	pipe_close(&ba);

	/* two masters must refuse each other */
	a = make("mm_a", 0);
	b = make("mm_b", 0);
	pipe_init(&ab, b, 0);
	pipe_init(&ba, a, 0);
	gbab_link_net_attach(a, 0, pipe_send, &ab);
	gbab_link_net_attach(b, 0, pipe_send, &ba);
	gbab_link_net_hello(a);
	gbab_link_net_hello(b);
	sleep_ms(300);
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_LOST && gbab_link_status(b) == GBAB_LINK_NET_LOST, "master+master refused");
	gbab_link_net_detach(a);
	gbab_link_net_detach(b);
	pipe_close(&ab);
	pipe_close(&ba);
	gbab_destroy(a);
	gbab_destroy(b);

	/* garbage messages must be ignored */
	a = make("junk_a", 0);
	uint8_t junk[8] = {0xEE, 1, 2, 3, 4, 5, 6, 7};
	CHECK(gbab_link_net_attach(a, 0, pipe_send, &ab) == GBAB_OK, "attach");
	gbab_link_net_receive(a, junk, 8);
	gbab_link_net_receive(a, junk, 3);
	gbab_link_net_receive(a, NULL, 8);
	CHECK(gbab_link_status(a) == GBAB_LINK_NET_WAITING, "junk ignored");
	gbab_destroy(a);
}

/* ---- soft reset ---- */

static bool wait_resets(GBAB* g, uint32_t n, int timeoutMs) {
	int64_t end = now_ms() + timeoutMs;
	while (now_ms() < end) {
		if (gbab_reset_count(g) >= n) {
			return true;
		}
		sleep_ms(5);
	}
	return false;
}

static void test_softreset(void) {
	printf("[reset] key chord soft reset, manual reset, battery save kept\n");
	GBAB* g = make("sr", 1);
	struct Pump p;
	pump_start(&p, g);
	CHECK(wait_counter(g, 30, 8000), "no progress");
	CHECK(gbab_reset_count(g) == 0, "count starts at 0");
	CHECK(gbab_read8(g, SRAM + 3) == 1, "boot counter %u, want 1", gbab_read8(g, SRAM + 3));

	/* the game writes to its battery save */
	gbab_set_keys(g, GBAB_KEY_R);
	sleep_ms(200);
	gbab_set_keys(g, 0);
	sleep_ms(100);
	CHECK(gbab_read8(g, SRAM) == 0xA5 && gbab_read8(g, SRAM + 1) == 0x5A, "save marker 0x%02X%02X", gbab_read8(g, SRAM), gbab_read8(g, SRAM + 1));

	/* three of the four keys: nothing happens, the game sees them */
	gbab_set_keys(g, GBAB_KEY_A | GBAB_KEY_B | GBAB_KEY_START);
	sleep_ms(1500);
	CHECK(gbab_reset_count(g) == 0, "3 of 4 keys must not reset");
	CHECK(gbab_read32(g, A_KEYS) == 0xB, "game sees A+B+START: 0x%X", gbab_read32(g, A_KEYS));
	gbab_set_keys(g, 0);
	sleep_ms(100);

	/* the whole chord: hidden from the game, resets once after ~1 s */
	uint32_t frameBefore = gbab_read32(g, A_FRAME);
	CHECK(frameBefore > 100, "ran long enough: %u", frameBefore);
	int64_t t0 = now_ms();
	gbab_set_keys(g, CHORD);
	sleep_ms(150);
	CHECK(gbab_read32(g, A_KEYS) == 0, "chord keys hidden from the game: 0x%X", gbab_read32(g, A_KEYS));
	CHECK(gbab_reset_count(g) == 0, "no reset before the hold time");
	CHECK(wait_resets(g, 1, 3000), "chord never reset the game");
	int64_t dt = now_ms() - t0;
	printf("  reset %lld ms after the chord was pressed\n", (long long) dt);
	CHECK(dt >= 950 && dt <= 1700, "reset after %lld ms, want ~1000", (long long) dt);
	sleep_ms(300);
	uint32_t after = gbab_read32(g, A_FRAME);
	CHECK(after < frameBefore, "game restarted: frame counter %u -> %u", frameBefore, after);
	CHECK(gbab_read8(g, SRAM + 3) == 2, "boot counter after reset %u, want 2", gbab_read8(g, SRAM + 3));
	CHECK(gbab_read8(g, SRAM) == 0xA5 && gbab_read8(g, SRAM + 1) == 0x5A, "battery save survives the reset");
	sleep_ms(1500); /* still holding: must not fire again */
	CHECK(gbab_reset_count(g) == 1, "one reset per hold, got %u", gbab_reset_count(g));
	gbab_set_keys(g, 0);
	sleep_ms(100);
	gbab_set_keys(g, GBAB_KEY_A);
	sleep_ms(150);
	CHECK(gbab_read32(g, A_KEYS) == 1, "keys visible again after release: 0x%X", gbab_read32(g, A_KEYS));
	gbab_set_keys(g, 0);
	sleep_ms(100);

	/* pressing it again works again */
	gbab_set_keys(g, CHORD);
	CHECK(wait_resets(g, 2, 3000), "second hold did not reset");
	gbab_set_keys(g, 0);
	sleep_ms(200);

	/* released too early: no reset */
	gbab_set_keys(g, CHORD);
	sleep_ms(500);
	gbab_set_keys(g, 0);
	sleep_ms(1200);
	CHECK(gbab_reset_count(g) == 2, "early release must not reset (%u)", gbab_reset_count(g));

	/* custom chord and hold time; other keys still reach the game */
	gbab_set_soft_reset(g, GBAB_KEY_START | GBAB_KEY_SELECT, 300);
	gbab_set_keys(g, GBAB_KEY_START | GBAB_KEY_SELECT | GBAB_KEY_A);
	sleep_ms(150);
	CHECK(gbab_read32(g, A_KEYS) == 1, "only A visible: 0x%X", gbab_read32(g, A_KEYS));
	CHECK(wait_resets(g, 3, 2000), "custom chord did not reset");
	gbab_set_keys(g, 0);
	sleep_ms(200);

	/* changing the chord while it is held re-evaluates (now disabled) */
	gbab_set_keys(g, GBAB_KEY_START | GBAB_KEY_SELECT);
	sleep_ms(100);
	gbab_set_soft_reset(g, 0, 0);
	sleep_ms(150);
	CHECK(gbab_read32(g, A_KEYS) == 0xC, "chord disabled while held: game sees 0x%X", gbab_read32(g, A_KEYS));
	gbab_set_keys(g, 0);
	sleep_ms(100);

	/* disabled: even the standard four keys do nothing */
	gbab_set_keys(g, CHORD);
	sleep_ms(1500);
	CHECK(gbab_reset_count(g) == 3, "disabled chord must not reset (%u)", gbab_reset_count(g));
	CHECK(gbab_read32(g, A_KEYS) == 0xF, "disabled chord: game sees all keys 0x%X", gbab_read32(g, A_KEYS));
	gbab_set_keys(g, 0);
	sleep_ms(100);

	/* not while paused */
	gbab_set_soft_reset(g, CHORD, 200);
	gbab_set_paused(g, 1);
	gbab_set_keys(g, CHORD);
	sleep_ms(700);
	CHECK(gbab_reset_count(g) == 3, "no chord reset while paused (%u)", gbab_reset_count(g));
	gbab_set_keys(g, 0);

	/* a manual reset while paused must not hang and keeps the game paused */
	gbab_reset(g);
	CHECK(gbab_reset_count(g) == 4, "manual reset while paused (%u)", gbab_reset_count(g));
	CHECK(gbab_is_paused(g), "still paused");
	gbab_set_paused(g, 0);
	CHECK(wait_counter(g, 10, 5000), "runs again after reset while paused");
	CHECK(gbab_read8(g, SRAM) == 0xA5, "battery save still there");

	pump_stop(&p);
	gbab_destroy(g);

	/* destroying while the chord is held (watcher busy or waiting) must be clean */
	int i;
	for (i = 0; i < 12; ++i) {
		GBAB* h = make("sr2", i & 1);
		gbab_set_soft_reset(h, CHORD, (i % 3) * 5);
		gbab_set_keys(h, CHORD);
		if (i % 4 == 3) {
			sleep_ms(30);
		}
		gbab_destroy(h);
	}
	CHECK(true, "destroy with the chord held never hung");
}

/* ---- saves: persistence after the process is killed ---- */

static int child_main(const char* rom, const char* save) {
	GBAB* g = gbab_create();
	if (gbab_load_rom(g, rom, save, NULL) != GBAB_OK) {
		return 10;
	}
	gbab_set_audio_active(g, 0);
	if (gbab_start(g) != GBAB_OK) {
		return 11;
	}
	int64_t end = now_ms() + 8000;
	while (gbab_read32(g, A_FRAME) < 30 && now_ms() < end) {
		sleep_ms(2);
	}
	gbab_set_keys(g, GBAB_KEY_R); /* the game "saves" */
	uint32_t f = gbab_read32(g, A_FRAME);
	while (gbab_read32(g, A_FRAME) < f + 8 && now_ms() < end) {
		sleep_ms(2);
	}
	gbab_set_keys(g, 0);
	f = gbab_read32(g, A_FRAME);
	while (gbab_read32(g, A_FRAME) < f + 3 && now_ms() < end) {
		sleep_ms(2);
	}
	/* No flush, no destroy: the system just kills the app. */
	raise(SIGKILL);
	return 12;
}

static long file_size(const char* path) {
	struct stat st;
	return stat(path, &st) == 0 ? (long) st.st_size : -1;
}

static void test_saves(void) {
	printf("[saves] battery save survives a killed app, flush, state load keeps game and save consistent\n");
	char save[400], cmd[900];
	snprintf(save, sizeof(save), "%s/persist.sav", g_tmp);
	snprintf(cmd, sizeof(cmd), "exec '%s' '%s' --child '%s'", g_self, g_rom, save);
	int status = system(cmd);
	CHECK((WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL) || (WIFEXITED(status) && WEXITSTATUS(status) == 128 + SIGKILL),
	      "child must die by SIGKILL, status 0x%X", status);
	CHECK(file_size(save) >= 0x8000, "save file size %ld", file_size(save));
	unsigned char raw[8] = {0};
	FILE* f = fopen(save, "rb");
	CHECK(f && fread(raw, 1, 8, f) == 8, "read save file");
	if (f) {
		fclose(f);
	}
	CHECK(raw[0] == 0xA5 && raw[1] == 0x5A, "progress in the file after SIGKILL: %02X %02X", raw[0], raw[1]);
	CHECK(raw[3] == 1, "boot counter in the file: %u", raw[3]);

	/* a new session picks the save up */
	GBAB* g = gbab_create();
	CHECK(gbab_load_rom(g, g_rom, save, NULL) == GBAB_OK, "reload");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush before start");
	gbab_set_audio_active(g, 0);
	CHECK(gbab_start(g) == GBAB_OK, "start");
	CHECK(wait_counter(g, 10, 5000), "no progress");
	CHECK(gbab_read8(g, SRAM) == 0xA5 && gbab_read8(g, SRAM + 1) == 0x5A, "game sees its save again");
	CHECK(gbab_read8(g, SRAM + 3) == 2, "second boot: counter %u", gbab_read8(g, SRAM + 3));
	CHECK(gbab_flush_save(NULL) == GBAB_ERR_STATE, "flush(NULL)");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush while running");
	f = fopen(save, "rb");
	CHECK(f && fread(raw, 1, 8, f) == 8 && raw[3] == 2, "flushed counter in the file: %u", raw[3]);
	if (f) {
		fclose(f);
	}
	gbab_destroy(g);

	/* A state restores the game AND its save to the same moment, and what the
	 * game saves afterwards still reaches the file. */
	snprintf(save, sizeof(save), "%s/policy.sav", g_tmp);
	char state[400];
	snprintf(state, sizeof(state), "%s/policy.ss", g_tmp);
	/* an existing 32 KiB save file: the core knows it is SRAM from the start (as
	 * it does for any game it recognizes), so the state below holds that type */
	f = fopen(save, "wb");
	if (f) {
		unsigned char zeros[0x8000];
		memset(zeros, 0, sizeof(zeros));
		fwrite(zeros, 1, sizeof(zeros), f);
		fclose(f);
	}
	g = gbab_create();
	CHECK(gbab_load_rom(g, g_rom, save, NULL) == GBAB_OK, "load");
	gbab_set_audio_active(g, 0);
	gbab_start(g);
	CHECK(wait_counter(g, 20, 5000), "no progress");
	CHECK(gbab_read8(g, SRAM) == 0, "fresh save is empty");
	CHECK(gbab_state_save(g, state) == GBAB_OK, "state saved before the in-game save");
	gbab_set_keys(g, GBAB_KEY_R);
	wait_frames(g, 6);
	gbab_set_keys(g, 0);
	wait_frames(g, 3);
	CHECK(gbab_read8(g, SRAM) == 0xA5, "game saved");
	CHECK(gbab_flush_save(g) == GBAB_OK, "flush");
	CHECK(gbab_state_load(g, state) == GBAB_OK, "state load");
	CHECK(gbab_read8(g, SRAM) == 0 && gbab_read8(g, SRAM + 1) == 0,
	      "state restores its own save (game and save agree): %02X", gbab_read8(g, SRAM));
	f = fopen(save, "rb");
	CHECK(f && fread(raw, 1, 8, f) == 8 && raw[0] == 0, "the restored save is already in the file: %02X", raw[0]);
	if (f) {
		fclose(f);
	}
	CHECK(wait_counter(g, gbab_read32(g, A_FRAME) + 3, 5000), "runs after state load");
	gbab_set_keys(g, GBAB_KEY_R); /* the game saves again after the load */
	wait_frames(g, 6);
	gbab_set_keys(g, 0);
	wait_frames(g, 3);
	CHECK(gbab_read8(g, SRAM) == 0xA5, "game saves after a state load");
	gbab_destroy(g);
	f = fopen(save, "rb");
	CHECK(f && fread(raw, 1, 8, f) == 8 && raw[0] == 0xA5 && raw[1] == 0x5A,
	      "progress made after the state load persists: %02X %02X", raw[0], raw[1]);
	if (f) {
		fclose(f);
	}
}

int main(int argc, char** argv) {
	if (argc < 2) {
		fprintf(stderr, "usage: %s rom.gba [filter]\n", argv[0]);
		return 2;
	}
	g_rom = argv[1];
	g_self = argv[0];
	if (argc > 3 && strcmp(argv[2], "--child") == 0) {
		return child_main(argv[1], argv[3]);
	}
	const char* filter = argc > 2 ? argv[2] : NULL;
	snprintf(g_tmp, sizeof(g_tmp), "/tmp/gbab_test_XXXXXX");
	if (!mkdtemp(g_tmp)) {
		perror("mkdtemp");
		return 2;
	}
	pthread_t wd;
	pthread_create(&wd, NULL, watchdog, NULL);
	pthread_detach(wd);

	struct {
		const char* name;
		void (*fn)(void);
	} tests[] = {
	    {"basic", test_basic},
	    {"speed", test_speed},
	    {"states", test_savestates},
	    {"reset", test_softreset},
	    {"saves", test_saves},
	    {"cheats", test_cheats},
	    {"local", test_local_link},
	    {"swap", test_swap_stress},
	    {"resume", test_resume_invariants},
	    {"net", test_net_link},
	    {"netwan", test_net_wan},
	    {"bye", test_net_goodbye_and_destroy},
	};
	size_t i;
	for (i = 0; i < sizeof(tests) / sizeof(tests[0]); ++i) {
		if (!filter || strcmp(filter, tests[i].name) == 0) {
			tests[i].fn();
			fflush(stdout);
		}
	}
	printf("\n%d checks passed, %d failed\n", g_pass, g_fail);
	char cmd[300];
	snprintf(cmd, sizeof(cmd), "rm -rf %s", g_tmp);
	if (system(cmd)) {
	}
	return g_fail ? 1 : 0;
}
