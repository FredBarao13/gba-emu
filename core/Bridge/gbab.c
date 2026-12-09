#include "gbab.h"
#include "gbab_internal.h"
#include "gbab_netlink.h"

#include <mgba/core/cheats.h>
#include <mgba/core/config.h>
#include <mgba/core/core.h>
#include <mgba/core/lockstep.h>
#include <mgba/core/log.h>
#include <mgba/core/serialize.h>
#include <mgba/core/sync.h>
#include <mgba/core/thread.h>
#include <mgba/internal/gba/cheats.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/sio/lockstep.h>
#include <mgba-util/audio-buffer.h>
#include <mgba-util/audio-resampler.h>
#include <mgba-util/vfs.h>

#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* gbab_copy_frame hands out 4 bytes per pixel (R,G,B,X): that is mGBA's
 * default 32-bit mColor. A 16-bit color build would need a conversion. */
_Static_assert(sizeof(mColor) == 4, "gbab expects a 32-bit mColor build of mGBA");

#define MAX_CHEATS 512
#define OUT_BUFFER_FRAMES 8192
#define SYNC_AUDIO_FRAMES 1024

enum LinkKind {
	LINK_NONE = 0,
	LINK_LOCAL,
	LINK_NET,
};

struct GBABLocalLink;

struct GBAB {
	struct mCore* core;
	struct mCoreThread thread;
	bool loaded;
	bool started;
	bool paused;

	/* video */
	mColor* vbuf;
	uint32_t* pub;
	uint32_t pubFrame;
	pthread_mutex_t frameMutex;

	/* audio */
	pthread_mutex_t audioMutex;
	struct mAudioBuffer outBuf;
	struct mAudioResampler resampler;
	bool audioInit;
	unsigned outRate;
	volatile int audioActive;
	volatile float speed;
	volatile int muteFF;

	/* input + soft-reset chord (all guarded by keyMutex) */
	pthread_mutex_t keyMutex;
	pthread_cond_t keyCond;
	pthread_t watcher;
	bool watcherStop;
	uint32_t rawKeys;
	uint32_t chord;
	int holdMs;
	bool chordDown;
	bool chordFired;
	int64_t chordSince;
	uint32_t resetCount; /* atomic */
	uint32_t loadCount;  /* atomic: save states loaded */

	/* per-frame hook (RetroAchievements). Changed only with the core thread interrupted or
	 * stopped; read on the core thread from the frame callback. */
	gbab_hook_fn hook;
	void* hookCtx;
	uint32_t hookSeenReset;
	uint32_t hookSeenLoad;

	/* cheats */
	struct mCheatSet* cheats[MAX_CHEATS];

	/* link */
	enum LinkKind linkKind;
	struct GBABLocalLink* local;
	struct GBABNetLink* net;
	pthread_mutex_t netMutex; /* guards net, netBusy */
	pthread_cond_t netIdle;
	int netBusy;              /* callers currently using `net` outside the lock */
};

/* ---- logging ---- */

static struct mLogger g_logger;
static struct mLogFilter g_filter;
static pthread_once_t g_logOnce = PTHREAD_ONCE_INIT;

static void _logFn(struct mLogger* logger, int category, enum mLogLevel level, const char* format, va_list args) {
	(void) logger;
	static int enabled = -1;
	if (enabled < 0) {
		enabled = getenv("GBAB_LOG") != NULL;
	}
	if (!enabled) {
		return;
	}
	fprintf(stderr, "[%s] ", mLogCategoryName(category));
	vfprintf(stderr, format, args);
	fputc('\n', stderr);
	(void) level;
}

static void _initLogging(void) {
	mLogFilterInit(&g_filter);
	g_logger.log = _logFn;
	g_logger.filter = &g_filter;
	mLogSetDefaultLogger(&g_logger);
}

/* ---- helpers ---- */

static bool _running(const GBAB* g) {
	return g && g->loaded && g->started;
}

static int64_t _nowMs(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void _deadlineIn(struct timespec* ts, int64_t ms) {
	clock_gettime(CLOCK_REALTIME, ts);
	ts->tv_sec += (time_t) (ms / 1000);
	ts->tv_nsec += (long) (ms % 1000) * 1000000L;
	if (ts->tv_nsec >= 1000000000L) {
		ts->tv_sec += 1;
		ts->tv_nsec -= 1000000000L;
	}
}

/* Soft-reset chord. Called with keyMutex held. Returns the keys the game
 * gets to see: while the whole chord is down, those keys are hidden. */
static uint32_t _chordFilterLocked(GBAB* g, uint32_t keys) {
	uint32_t chord = g->chord;
	bool down = chord && (keys & chord) == chord;
	if (down) {
		if (!g->chordDown) {
			g->chordDown = true;
			g->chordFired = false;
			g->chordSince = _nowMs();
			pthread_cond_signal(&g->keyCond);
		}
		return keys & ~chord;
	}
	if (g->chordDown) {
		g->chordDown = false;
		pthread_cond_signal(&g->keyCond);
	}
	return keys;
}

/* Waits for the chord to be held long enough, then resets once per hold.
 * mCoreThreadReset blocks until the core has processed the request, so this
 * cannot be done from the core thread: hence this small thread. It never
 * touches the core while holding keyMutex. */
static void* _watcherMain(void* arg) {
	GBAB* g = arg;
	pthread_mutex_lock(&g->keyMutex);
	while (!g->watcherStop) {
		if (!g->chordDown || g->chordFired) {
			pthread_cond_wait(&g->keyCond, &g->keyMutex);
			continue;
		}
		int64_t due = g->chordSince + g->holdMs;
		int64_t now = _nowMs();
		if (now < due) {
			struct timespec ts;
			_deadlineIn(&ts, due - now);
			pthread_cond_timedwait(&g->keyCond, &g->keyMutex, &ts);
			continue;
		}
		g->chordFired = true;
		pthread_mutex_unlock(&g->keyMutex);
		if (!g->paused) {
			gbab_reset(g);
		}
		pthread_mutex_lock(&g->keyMutex);
	}
	pthread_mutex_unlock(&g->keyMutex);
	return NULL;
}

static void _frameCallback(struct mCoreThread* thread) {
	GBAB* g = thread->userData;
	size_t i;
	pthread_mutex_lock(&g->frameMutex);
	for (i = 0; i < GBAB_WIDTH * GBAB_HEIGHT; ++i) {
		g->pub[i] = g->vbuf[i] | 0xFF000000u;
	}
	++g->pubFrame;
	pthread_mutex_unlock(&g->frameMutex);

	if (g->hook) {
		int flags = GBAB_HOOK_FRAME;
		uint32_t resets = __atomic_load_n(&g->resetCount, __ATOMIC_SEQ_CST);
		uint32_t loads = __atomic_load_n(&g->loadCount, __ATOMIC_SEQ_CST);
		if (resets != g->hookSeenReset || loads != g->hookSeenLoad) {
			/* The emulated memory jumped (reset or save state): the hook must start over. */
			flags |= GBAB_HOOK_RESET;
			g->hookSeenReset = resets;
			g->hookSeenLoad = loads;
		}
		g->hook(g->hookCtx, g->core, flags);
	}
}

static double _baseFps(GBAB* g) {
	int32_t cycles = g->core->frameCycles(g->core);
	int32_t freq = g->core->frequency(g->core);
	if (cycles <= 0 || freq <= 0) {
		return 59.7275;
	}
	return (double) freq / (double) cycles;
}

/* Applies speed + audio-active to the thread's sync. Core thread must be
 * interrupted (or not started). */
static void _applySyncLocked(GBAB* g) {
	if (!g->started) {
		return;
	}
	struct mCoreSync* sync = &g->thread.impl->sync;
	float speed = g->speed;
	bool paced = speed > 0.f && g->audioActive;
	sync->audioWait = paced;
	if (speed > 0.f) {
		sync->fpsTarget = (float) (_baseFps(g) * speed);
	}
	sync->videoFrameWait = false;
	/* Wake the core thread if it was blocked waiting for audio. */
	pthread_mutex_lock(&g->audioMutex);
	mCoreSyncLockAudio(sync);
	mCoreSyncConsumeAudio(sync);
	pthread_mutex_unlock(&g->audioMutex);
}

static void _applySync(GBAB* g) {
	if (!g->started) {
		return;
	}
	mCoreThreadInterrupt(&g->thread);
	_applySyncLocked(g);
	mCoreThreadContinue(&g->thread);
}

/* ---- lifecycle ---- */

GBAB* gbab_create(void) {
	pthread_once(&g_logOnce, _initLogging);
	GBAB* g = calloc(1, sizeof(*g));
	if (!g) {
		return NULL;
	}
	pthread_mutex_init(&g->frameMutex, NULL);
	pthread_mutex_init(&g->audioMutex, NULL);
	pthread_mutex_init(&g->netMutex, NULL);
	pthread_cond_init(&g->netIdle, NULL);
	pthread_mutex_init(&g->keyMutex, NULL);
	pthread_cond_init(&g->keyCond, NULL);
	g->audioActive = 1;
	g->speed = 1.f;
	g->muteFF = 1;
	g->chord = GBAB_KEY_A | GBAB_KEY_B | GBAB_KEY_SELECT | GBAB_KEY_START;
	g->holdMs = 1000;
	g->pub = calloc(GBAB_WIDTH * GBAB_HEIGHT, sizeof(uint32_t));
	g->vbuf = calloc(GBAB_WIDTH * GBAB_HEIGHT, sizeof(mColor));
	if (g->pub && g->vbuf && pthread_create(&g->watcher, NULL, _watcherMain, g) == 0) {
		return g;
	}
	free(g->pub);
	free(g->vbuf);
	pthread_mutex_destroy(&g->audioMutex);
	pthread_mutex_destroy(&g->frameMutex);
	pthread_mutex_destroy(&g->netMutex);
	pthread_cond_destroy(&g->netIdle);
	pthread_mutex_destroy(&g->keyMutex);
	pthread_cond_destroy(&g->keyCond);
	free(g);
	return NULL;
}

void gbab_destroy(GBAB* g) {
	if (!g) {
		return;
	}
	/* The watcher may be inside gbab_reset: stop it while the core still runs. */
	pthread_mutex_lock(&g->keyMutex);
	g->watcherStop = true;
	pthread_cond_signal(&g->keyCond);
	pthread_mutex_unlock(&g->keyMutex);
	pthread_join(g->watcher, NULL);
	if (g->linkKind == LINK_NET) {
		gbab_link_net_detach(g);
	} else if (g->linkKind == LINK_LOCAL) {
		gbab_unlink_local(g, NULL);
	}
	if (g->started) {
		mCoreThreadEnd(&g->thread);
		mCoreThreadJoin(&g->thread);
		g->started = false;
	}
	if (g->core) {
		if (g->loaded) {
			g->core->unloadROM(g->core);
		}
		mCoreConfigDeinit(&g->core->config);
		g->core->deinit(g->core);
		g->core = NULL;
	}
	if (g->audioInit) {
		mAudioResamplerDeinit(&g->resampler);
		mAudioBufferDeinit(&g->outBuf);
	}
	pthread_mutex_destroy(&g->frameMutex);
	pthread_mutex_destroy(&g->audioMutex);
	pthread_mutex_destroy(&g->netMutex);
	pthread_cond_destroy(&g->netIdle);
	pthread_mutex_destroy(&g->keyMutex);
	pthread_cond_destroy(&g->keyCond);
	free(g->pub);
	free(g->vbuf);
	free(g);
}

int gbab_load_rom(GBAB* g, const char* romPath, const char* savePath, const char* biosPath) {
	if (!g || !romPath || !savePath) {
		return GBAB_ERR_ARG;
	}
	if (g->loaded) {
		return GBAB_ERR_STATE;
	}
	struct mCore* core = mCoreCreate(mPLATFORM_GBA);
	if (!core) {
		return GBAB_ERR_LOAD;
	}
	if (!core->init(core)) {
		free(core);
		return GBAB_ERR_LOAD;
	}
	mCoreInitConfig(core, NULL);
	struct mCoreOptions opts = {
		.useBios = biosPath != NULL,
		.skipBios = biosPath == NULL,
		.rewindEnable = false,
		.audioBuffers = SYNC_AUDIO_FRAMES,
		.videoSync = false,
		.audioSync = true,
		.volume = 0x100,
		.logLevel = mLOG_WARN | mLOG_ERROR | mLOG_FATAL,
	};
	mCoreConfigLoadDefaults(&core->config, &opts);
	mCoreLoadForeignConfig(core, &core->config);

	core->setVideoBuffer(core, g->vbuf, GBAB_WIDTH);

	if (!mCoreLoadFile(core, romPath)) {
		mCoreConfigDeinit(&core->config);
		core->deinit(core);
		return GBAB_ERR_LOAD;
	}
	if (!mCoreLoadSaveFile(core, savePath, false)) {
		core->unloadROM(core);
		mCoreConfigDeinit(&core->config);
		core->deinit(core);
		return GBAB_ERR_IO;
	}
	if (biosPath) {
		struct VFile* bios = VFileOpen(biosPath, O_RDONLY);
		if (bios) {
			if (!core->loadBIOS(core, bios, 0)) {
				bios->close(bios);
			}
		}
	}
	core->reset(core);

	g->core = core;
	g->loaded = true;
	return GBAB_OK;
}

int gbab_start(GBAB* g) {
	if (!g || !g->loaded) {
		return GBAB_ERR_STATE;
	}
	if (g->started) {
		return GBAB_OK;
	}
	memset(&g->thread, 0, sizeof(g->thread));
	g->thread.core = g->core;
	g->thread.userData = g;
	g->thread.frameCallback = _frameCallback;
	g->thread.logger.logger = &g_logger;
	if (!mCoreThreadStart(&g->thread)) {
		return GBAB_ERR_STATE;
	}
	g->started = true;
	_applySync(g);
	return GBAB_OK;
}

void gbab_set_paused(GBAB* g, int paused) {
	if (!_running(g)) {
		return;
	}
	if (paused && !g->paused) {
		mCoreThreadPause(&g->thread);
	} else if (!paused && g->paused) {
		mCoreThreadUnpause(&g->thread);
	}
	g->paused = paused != 0;
}

int gbab_is_paused(GBAB* g) {
	return g && g->paused;
}

void gbab_reset(GBAB* g) {
	if (!_running(g)) {
		return;
	}
	mCoreThreadReset(&g->thread);
	__atomic_add_fetch(&g->resetCount, 1, __ATOMIC_SEQ_CST);
}

uint32_t gbab_reset_count(GBAB* g) {
	return g ? __atomic_load_n(&g->resetCount, __ATOMIC_SEQ_CST) : 0;
}

/* The battery save is a memory-mapped file (so the OS keeps what the game
 * wrote even if the process is killed); this makes sure it also reaches the
 * storage right now, like mGBA's own periodic clean-up does. */
int gbab_flush_save(GBAB* g) {
	if (!g || !g->loaded) {
		return GBAB_ERR_STATE;
	}
	bool running = _running(g);
	if (running) {
		mCoreThreadInterrupt(&g->thread);
	}
	struct GBA* gba = g->core->board;
	struct GBASavedata* sd = &gba->memory.savedata;
	int result = GBAB_OK;
	if (sd->vf && (sd->mapMode & MAP_WRITE) && sd->data) {
		if (sd->maskWriteback) {
			GBASavedataUnmask(sd);
		}
		size_t size = GBASavedataSize(sd);
		if (size && !sd->vf->sync(sd->vf, sd->data, size)) {
			result = GBAB_ERR_IO;
		} else {
			GBASavedataRTCWrite(sd);
		}
	}
	if (running) {
		mCoreThreadContinue(&g->thread);
	}
	return result;
}

void gbab_game_title(GBAB* g, char* out, size_t n) {
	if (!out || n == 0) {
		return;
	}
	out[0] = '\0';
	if (!g || !g->loaded) {
		return;
	}
	struct mGameInfo info;
	memset(&info, 0, sizeof(info));
	g->core->getGameInfo(g->core, &info);
	snprintf(out, n, "%s", info.title);
}

void gbab_game_code(GBAB* g, char* out, size_t n) {
	if (!out || n == 0) {
		return;
	}
	out[0] = '\0';
	if (!g || !g->loaded) {
		return;
	}
	struct mGameInfo info;
	memset(&info, 0, sizeof(info));
	g->core->getGameInfo(g->core, &info);
	snprintf(out, n, "%s", info.code);
}

/* ---- video ---- */

uint32_t gbab_copy_frame(GBAB* g, uint32_t* dst) {
	if (!g || !dst) {
		return 0;
	}
	uint32_t frame;
	pthread_mutex_lock(&g->frameMutex);
	memcpy(dst, g->pub, GBAB_WIDTH * GBAB_HEIGHT * sizeof(uint32_t));
	frame = g->pubFrame;
	pthread_mutex_unlock(&g->frameMutex);
	return frame;
}

/* ---- audio ---- */

size_t gbab_audio_render(GBAB* g, int16_t* out, size_t frames, unsigned outRate) {
	if (!out || frames == 0) {
		return 0;
	}
	if (!_running(g) || outRate == 0) {
		memset(out, 0, frames * 2 * sizeof(int16_t));
		return 0;
	}
	pthread_mutex_lock(&g->audioMutex);
	if (!g->audioInit) {
		mAudioBufferInit(&g->outBuf, OUT_BUFFER_FRAMES, 2);
		mAudioResamplerInit(&g->resampler, mINTERPOLATOR_SINC);
		g->audioInit = true;
		g->outRate = 0;
	}
	if (g->outRate != outRate) {
		mAudioBufferClear(&g->outBuf);
		mAudioResamplerSetDestination(&g->resampler, &g->outBuf, outRate);
		g->outRate = outRate;
	}

	struct mCoreSync* sync = &g->thread.impl->sync;
	struct mAudioBuffer* src = g->core->getAudioBuffer(g->core);
	unsigned srcRate = g->core->audioSampleRate(g->core);
	double ratio = 1.0;
	if (sync->fpsTarget > 0) {
		ratio = mCoreCalculateFramerateRatio(g->core, sync->fpsTarget);
	}
	if (g->speed <= 0.f) {
		ratio = 1.0; /* unlimited: keep audio at 1x, it will just be dropped/muted */
	}

	size_t samples = frames < 512 ? 512 : frames;
	mCoreSyncLockAudio(sync);
	if (sync->audioWait) {
		double high = samples + g->resampler.highWaterMark + g->resampler.lowWaterMark + (samples >> 6);
		high *= srcRate / (ratio * outRate);
		size_t cap = mAudioBufferCapacity(src);
		if (high >= (double) cap) {
			high = (double) cap;
		}
		sync->audioHighWater = (size_t) high;
	}
	mAudioResamplerSetSource(&g->resampler, src, srcRate / ratio, true);
	mAudioResamplerProcess(&g->resampler);
	mCoreSyncConsumeAudio(sync);

	size_t got = mAudioBufferRead(&g->outBuf, out, frames);
	bool mute = g->muteFF && (g->speed <= 0.f || g->speed > 1.001f);
	if (mute) {
		memset(out, 0, got * 2 * sizeof(int16_t));
	}
	if (got < frames) {
		memset(out + got * 2, 0, (frames - got) * 2 * sizeof(int16_t));
	}
	pthread_mutex_unlock(&g->audioMutex);
	return mute ? 0 : got;
}

void gbab_set_audio_active(GBAB* g, int active) {
	if (!g) {
		return;
	}
	g->audioActive = active != 0;
	_applySync(g);
}

/* ---- input ---- */

void gbab_set_keys(GBAB* g, uint32_t keys) {
	if (!g || !g->core) {
		return;
	}
	keys &= 0x3FF;
	/* Key state is a plain word read by the core on its own thread; the
	 * frontends of mGBA itself set it without interrupting the thread. */
	pthread_mutex_lock(&g->keyMutex);
	g->rawKeys = keys;
	g->core->setKeys(g->core, _chordFilterLocked(g, keys));
	pthread_mutex_unlock(&g->keyMutex);
}

void gbab_set_soft_reset(GBAB* g, uint32_t chord, int holdMs) {
	if (!g) {
		return;
	}
	if (holdMs < 0) {
		holdMs = 0;
	}
	if (holdMs > 10000) {
		holdMs = 10000;
	}
	pthread_mutex_lock(&g->keyMutex);
	g->chord = chord & 0x3FF;
	g->holdMs = holdMs;
	uint32_t visible = _chordFilterLocked(g, g->rawKeys);
	pthread_cond_signal(&g->keyCond);
	if (g->core) {
		g->core->setKeys(g->core, visible);
	}
	pthread_mutex_unlock(&g->keyMutex);
}

/* ---- speed ---- */

void gbab_set_speed(GBAB* g, float multiplier) {
	if (!g) {
		return;
	}
	if (multiplier > 0.f) {
		if (multiplier < 0.25f) {
			multiplier = 0.25f;
		}
		if (multiplier > 32.f) {
			multiplier = 32.f;
		}
	} else {
		multiplier = 0.f;
	}
	g->speed = multiplier;
	_applySync(g);
}

float gbab_get_speed(GBAB* g) {
	return g ? g->speed : 1.f;
}

void gbab_set_mute_when_ff(GBAB* g, int mute) {
	if (g) {
		g->muteFF = mute != 0;
	}
}

/* ---- save states ---- */

/* A state carries a copy of the game's battery save and loading it puts that
 * copy back (into the .sav as well). That is deliberate: the game's RAM and the
 * save in flash/SRAM must belong to the same moment. Games like Pokemon Gen III
 * keep a rotating save counter in RAM; running an old RAM image against a newer
 * save would make the next in-game save lose to the older slot on the next boot.
 * The frontend warns the player and keeps a backup of the .sav before a load. */
#define STATE_SAVE_FLAGS (SAVESTATE_SAVEDATA)
#define STATE_LOAD_FLAGS (SAVESTATE_SAVEDATA)

int gbab_state_save(GBAB* g, const char* path) {
	if (!path) {
		return GBAB_ERR_ARG;
	}
	if (!_running(g) || g->linkKind != LINK_NONE) {
		return GBAB_ERR_STATE;
	}
	struct VFile* vf = VFileOpen(path, O_CREAT | O_TRUNC | O_RDWR);
	if (!vf) {
		return GBAB_ERR_IO;
	}
	mCoreThreadInterrupt(&g->thread);
	bool ok = mCoreSaveStateNamed(g->core, vf, STATE_SAVE_FLAGS);
	mCoreThreadContinue(&g->thread);
	vf->close(vf);
	if (!ok) {
		remove(path);
		return GBAB_ERR_STATE;
	}
	return GBAB_OK;
}

int gbab_state_load(GBAB* g, const char* path) {
	if (!path) {
		return GBAB_ERR_ARG;
	}
	if (!_running(g) || g->linkKind != LINK_NONE) {
		return GBAB_ERR_STATE;
	}
	struct VFile* vf = VFileOpen(path, O_RDONLY);
	if (!vf) {
		return GBAB_ERR_IO;
	}
	mCoreThreadInterrupt(&g->thread);
	bool ok = mCoreLoadStateNamed(g->core, vf, STATE_LOAD_FLAGS);
	if (ok) {
		__atomic_add_fetch(&g->loadCount, 1, __ATOMIC_SEQ_CST);
	}
	mCoreThreadContinue(&g->thread);
	vf->close(vf);
	if (ok) {
		gbab_flush_save(g); /* the restored save must reach the storage now */
	}
	return ok ? GBAB_OK : GBAB_ERR_STATE;
}

/* ---- cheats ---- */

static int _gbaCheatType(int type) {
	switch (type) {
	case GBAB_CHEAT_GAMESHARK:
		return GBA_CHEAT_GAMESHARK;
	case GBAB_CHEAT_ACTION_REPLAY:
		return GBA_CHEAT_PRO_ACTION_REPLAY;
	case GBAB_CHEAT_CODEBREAKER:
		return GBA_CHEAT_CODEBREAKER;
	case GBAB_CHEAT_VBA:
		return GBA_CHEAT_VBA;
	default:
		return GBA_CHEAT_AUTODETECT;
	}
}

static bool _isSep(char c) {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ';' || c == ',';
}

/* Mirrors the token pairing mGBA's own frontend uses: a code is either one
 * token or two tokens joined by a space ("XXXXXXXX YYYYYYYY"). Returns the
 * number of tokens that could not be parsed. */
static int _addCodeTokens(struct mCheatSet* set, const char* codes, int gbaType) {
	char* copy = strdup(codes);
	if (!copy) {
		return 1;
	}
	char buffer[128] = "";
	int failure = 0;
	char* p = copy;
	while (*p) {
		while (*p && _isSep(*p)) {
			++p;
		}
		if (!*p) {
			break;
		}
		char* start = p;
		while (*p && !_isSep(*p)) {
			++p;
		}
		char saved = *p;
		*p = '\0';
		const char* token = start;
		if (buffer[0]) {
			char joined[160];
			snprintf(joined, sizeof(joined), "%s %s", buffer, token);
			if (mCheatAddLine(set, joined, gbaType)) {
				buffer[0] = '\0';
			} else if (mCheatAddLine(set, token, gbaType)) {
				buffer[0] = '\0';
			} else {
				snprintf(buffer, sizeof(buffer), "%s", token);
				++failure;
			}
		} else if (!mCheatAddLine(set, token, gbaType)) {
			snprintf(buffer, sizeof(buffer), "%s", token);
		}
		*p = saved;
	}
	if (buffer[0]) {
		++failure;
	}
	free(copy);
	return failure;
}

int gbab_cheat_add(GBAB* g, const char* name, const char* codes, int type, int enabled) {
	if (!codes || !_running(g)) {
		return GBAB_ERR_STATE;
	}
	int slot = -1;
	int i;
	for (i = 0; i < MAX_CHEATS; ++i) {
		if (!g->cheats[i]) {
			slot = i;
			break;
		}
	}
	if (slot < 0) {
		return GBAB_ERR_CHEAT;
	}
	mCoreThreadInterrupt(&g->thread);
	struct mCheatDevice* device = g->core->cheatDevice(g->core);
	int result = GBAB_ERR_CHEAT;
	if (device) {
		struct mCheatSet* set = device->createSet(device, name && name[0] ? name : NULL);
		if (set) {
			mCheatAddSet(device, set);
			int failures = _addCodeTokens(set, codes, _gbaCheatType(type));
			if (failures || mCheatListSize(&set->list) == 0) {
				mCheatRemoveSet(device, set);
				mCheatSetDeinit(set);
			} else {
				set->enabled = enabled != 0;
				if (set->refresh) {
					set->refresh(set, device);
				}
				g->cheats[slot] = set;
				result = slot;
			}
		}
	}
	mCoreThreadContinue(&g->thread);
	return result;
}

int gbab_cheat_set_enabled(GBAB* g, int id, int enabled) {
	if (!_running(g) || id < 0 || id >= MAX_CHEATS || !g->cheats[id]) {
		return GBAB_ERR_ARG;
	}
	mCoreThreadInterrupt(&g->thread);
	struct mCheatDevice* device = g->core->cheatDevice(g->core);
	g->cheats[id]->enabled = enabled != 0;
	if (device) {
		mCheatRefresh(device, g->cheats[id]);
	}
	mCoreThreadContinue(&g->thread);
	return GBAB_OK;
}

int gbab_cheat_remove(GBAB* g, int id) {
	if (!_running(g) || id < 0 || id >= MAX_CHEATS || !g->cheats[id]) {
		return GBAB_ERR_ARG;
	}
	mCoreThreadInterrupt(&g->thread);
	struct mCheatDevice* device = g->core->cheatDevice(g->core);
	if (device) {
		mCheatRemoveSet(device, g->cheats[id]);
	}
	mCheatSetDeinit(g->cheats[id]);
	g->cheats[id] = NULL;
	mCoreThreadContinue(&g->thread);
	return GBAB_OK;
}

void gbab_cheat_clear(GBAB* g) {
	int i;
	for (i = 0; i < MAX_CHEATS; ++i) {
		if (g && g->cheats[i]) {
			gbab_cheat_remove(g, i);
		}
	}
}

/* ---- memory ---- */

uint32_t gbab_read8(GBAB* g, uint32_t a) {
	if (!_running(g)) {
		return 0;
	}
	mCoreThreadInterrupt(&g->thread);
	uint32_t v = g->core->busRead8(g->core, a);
	mCoreThreadContinue(&g->thread);
	return v;
}

uint32_t gbab_read16(GBAB* g, uint32_t a) {
	if (!_running(g)) {
		return 0;
	}
	mCoreThreadInterrupt(&g->thread);
	uint32_t v = g->core->busRead16(g->core, a);
	mCoreThreadContinue(&g->thread);
	return v;
}

uint32_t gbab_read32(GBAB* g, uint32_t a) {
	if (!_running(g)) {
		return 0;
	}
	mCoreThreadInterrupt(&g->thread);
	uint32_t v = g->core->busRead32(g->core, a);
	mCoreThreadContinue(&g->thread);
	return v;
}

uint32_t gbab_frame_count(GBAB* g) {
	if (!_running(g)) {
		return 0;
	}
	return g->core->frameCounter(g->core);
}

/* ---- local link (two cores in this process, mGBA lockstep) ---- */

struct GBABUser {
	struct mLockstepThreadUser u; /* must be first */
	int preferred;
};

struct GBABLocalLink {
	struct GBASIOLockstepCoordinator coord;
	struct GBABUser user[2];
	struct GBASIOLockstepDriver drv[2];
	GBAB* g[2];
	bool attached[2];
};

static int _requestedId(struct mLockstepUser* user) {
	return ((struct GBABUser*) user)->preferred;
}

int gbab_link_local(GBAB* a, GBAB* b) {
	if (!_running(a) || !_running(b) || a == b) {
		return GBAB_ERR_STATE;
	}
	if (a->linkKind != LINK_NONE || b->linkKind != LINK_NONE) {
		return GBAB_ERR_STATE;
	}
	struct GBABLocalLink* l = calloc(1, sizeof(*l));
	if (!l) {
		return GBAB_ERR_LINK;
	}
	l->g[0] = a;
	l->g[1] = b;
	mCoreThreadInterrupt(&a->thread);
	mCoreThreadInterrupt(&b->thread);
	/* Real games (FireRed, Emerald...) leave the serial port in multi-play mode even in the
	 * overworld, and the lockstep driver only learns about a mode when it is switched. So drop any
	 * game that is in multi-play mode back to normal mode first, attach the driver, and then put
	 * the mode bits back: to the driver it looks exactly like the game switching to multi-play
	 * itself. Entering the Cable Club re-initializes the port anyway. */
	struct GBA* gba[2] = {a->core->board, b->core->board};
	uint16_t modeBits[2] = {0, 0};
	bool wasMulti[2] = {false, false};
	int k;
	for (k = 0; k < 2; ++k) {
		if (gba[k]->sio.mode == GBA_SIO_MULTI) {
			wasMulti[k] = true;
			modeBits[k] = gba[k]->sio.siocnt & 0x3000;
			gba[k]->sio.siocnt &= ~0x3000;
			GBASIOWriteRCNT(&gba[k]->sio, gba[k]->sio.rcnt);
		}
	}
	GBASIOLockstepCoordinatorInit(&l->coord);
	int i;
	for (i = 0; i < 2; ++i) {
		GBAB* g = l->g[i];
		mLockstepThreadUserInit(&l->user[i].u, &g->thread);
		l->user[i].u.d.requestedId = _requestedId;
		l->user[i].preferred = i;
		GBASIOLockstepDriverCreate(&l->drv[i], &l->user[i].u.d);
		GBASIOLockstepCoordinatorAttach(&l->coord, &l->drv[i]);
		g->core->setPeripheral(g->core, mPERIPH_GBA_LINK_PORT, &l->drv[i].d);
		l->attached[i] = true;
		g->linkKind = LINK_LOCAL;
		g->local = l;
	}
	for (k = 0; k < 2; ++k) {
		if (wasMulti[k]) {
			gba[k]->sio.siocnt |= modeBits[k];
			GBASIOWriteRCNT(&gba[k]->sio, gba[k]->sio.rcnt);
		}
	}
	mCoreThreadContinue(&b->thread);
	mCoreThreadContinue(&a->thread);
	return GBAB_OK;
}

void gbab_unlink_local(GBAB* a, GBAB* b) {
	if (!a || a->linkKind != LINK_LOCAL || !a->local) {
		return;
	}
	struct GBABLocalLink* l = a->local;
	int i;
	for (i = 0; i < 2; ++i) {
		mCoreThreadInterrupt(&l->g[i]->thread);
	}
	for (i = 0; i < 2; ++i) {
		GBAB* g = l->g[i];
		g->core->setPeripheral(g->core, mPERIPH_GBA_LINK_PORT, NULL);
		if (l->attached[i] && l->drv[i].coordinator) {
			GBASIOLockstepCoordinatorDetach(&l->coord, &l->drv[i]);
		}
		l->attached[i] = false;
		g->linkKind = LINK_NONE;
		g->local = NULL;
	}
	GBASIOLockstepCoordinatorDeinit(&l->coord);
	/* A player that was asleep waiting for its partner would stay asleep forever:
	 * the coordinator only wakes the player that is still attached. */
	for (i = 0; i < 2; ++i) {
		mCoreThreadStopWaiting(&l->g[i]->thread);
	}
	for (i = 1; i >= 0; --i) {
		mCoreThreadContinue(&l->g[i]->thread);
	}
	free(l);
	(void) b;
}

/* ---- network link ---- */

int gbab_link_net_attach(GBAB* g, int role, gbab_send_fn send, void* ctx) {
	if (!_running(g) || g->linkKind != LINK_NONE || !send) {
		return GBAB_ERR_STATE;
	}
	struct GBABNetLink* n = GBABNetLinkCreate(role, send, ctx);
	if (!n) {
		return GBAB_ERR_LINK;
	}
	pthread_mutex_lock(&g->netMutex);
	g->net = n;
	g->linkKind = LINK_NET;
	pthread_mutex_unlock(&g->netMutex);
	mCoreThreadInterrupt(&g->thread);
	g->core->setPeripheral(g->core, mPERIPH_GBA_LINK_PORT, GBABNetLinkDriver(n));
	mCoreThreadContinue(&g->thread);
	return GBAB_OK;
}

static struct GBABNetLink* _netAcquire(GBAB* g) {
	struct GBABNetLink* n = NULL;
	pthread_mutex_lock(&g->netMutex);
	if (g->net) {
		n = g->net;
		++g->netBusy;
	}
	pthread_mutex_unlock(&g->netMutex);
	return n;
}

static void _netRelease(GBAB* g) {
	pthread_mutex_lock(&g->netMutex);
	if (--g->netBusy == 0) {
		pthread_cond_broadcast(&g->netIdle);
	}
	pthread_mutex_unlock(&g->netMutex);
}

void gbab_link_net_set_wait_ms(GBAB* g, int ms) {
	if (!g) {
		return;
	}
	struct GBABNetLink* n = _netAcquire(g);
	if (n) {
		GBABNetLinkSetWaitMs(n, ms);
		_netRelease(g);
	}
}

/* The send callback may re-enter gbab_link_net_receive (in-process
 * transports do), so no lock is held while calling into the link. */
int gbab_link_net_stats(GBAB* g, gbab_net_stats* out) {
	if (!out) {
		return 0;
	}
	memset(out, 0, sizeof(*out));
	out->rtt_ms = -1;
	if (!g) {
		return 0;
	}
	struct GBABNetLink* n = _netAcquire(g);
	if (!n) {
		return 0;
	}
	struct GBABNetLinkStats st;
	GBABNetLinkGetStats(n, &st);
	/* A device is either master or slave, so the other side's counters are 0. */
	out->requests = st.reqSent + st.reqReceived;
	out->answers = st.respReceived + st.respSent;
	out->dropped = st.reqDropped + st.respDropped;
	out->unanswered = st.reqUnanswered;
	out->silent = st.silent;
	out->rtt_ms = st.rttMs;
	out->backlog = st.backlog;
	out->max_backlog = st.maxBacklog;
	_netRelease(g);
	return 1;
}

void gbab_link_net_hello(GBAB* g) {
	if (!g) {
		return;
	}
	struct GBABNetLink* n = _netAcquire(g);
	if (n) {
		GBABNetLinkHello(n);
		_netRelease(g);
	}
}

void gbab_link_net_receive(GBAB* g, const uint8_t* data, size_t len) {
	if (!g) {
		return;
	}
	struct GBABNetLink* n = _netAcquire(g);
	if (n) {
		GBABNetLinkReceive(n, data, len);
		_netRelease(g);
	}
}

void gbab_link_net_detach(GBAB* g) {
	if (!g || g->linkKind != LINK_NET) {
		return;
	}
	pthread_mutex_lock(&g->netMutex);
	struct GBABNetLink* n = g->net;
	pthread_mutex_unlock(&g->netMutex);
	if (!n) {
		return;
	}
	/* Wake a master blocked waiting for the peer, and tell the peer bye. */
	GBABNetLinkShutdown(n);
	if (g->started) {
		mCoreThreadInterrupt(&g->thread);
		g->core->setPeripheral(g->core, mPERIPH_GBA_LINK_PORT, NULL);
		mCoreThreadContinue(&g->thread);
	}
	pthread_mutex_lock(&g->netMutex);
	g->net = NULL; /* no new users from here on */
	g->linkKind = LINK_NONE;
	while (g->netBusy > 0) {
		pthread_cond_wait(&g->netIdle, &g->netMutex);
	}
	pthread_mutex_unlock(&g->netMutex);
	GBABNetLinkDestroy(n);
}

int gbab_link_status(GBAB* g) {
	if (!g) {
		return GBAB_LINK_NONE;
	}
	switch (g->linkKind) {
	case LINK_LOCAL:
		return GBAB_LINK_LOCAL;
	case LINK_NET: {
		int status = GBAB_NL_LOST;
		struct GBABNetLink* n = _netAcquire(g);
		if (n) {
			status = GBABNetLinkStatus(n);
			_netRelease(g);
		}
		if (status == GBAB_NL_CONNECTED) {
			return GBAB_LINK_NET_CONNECTED;
		}
		return status == GBAB_NL_WAITING ? GBAB_LINK_NET_WAITING : GBAB_LINK_NET_LOST;
	}
	default:
		return GBAB_LINK_NONE;
	}
}

/* ---- internal API for gbab_ra.c (RetroAchievements) ---- */

struct mCore* gbab_internal_core(GBAB* g) {
	return g ? g->core : NULL;
}

void gbab_internal_set_hook(GBAB* g, gbab_hook_fn fn, void* ctx) {
	if (!g) {
		return;
	}
	bool interrupt = _running(g);
	if (interrupt) {
		mCoreThreadInterrupt(&g->thread);
	}
	g->hook = fn;
	g->hookCtx = fn ? ctx : NULL;
	g->hookSeenReset = __atomic_load_n(&g->resetCount, __ATOMIC_SEQ_CST);
	g->hookSeenLoad = __atomic_load_n(&g->loadCount, __ATOMIC_SEQ_CST);
	if (interrupt) {
		mCoreThreadContinue(&g->thread);
	}
}

/* RetroAchievements' view of the GBA: 0x000000-0x007FFF is internal work RAM, 0x008000-0x047FFF
 * external work RAM and 0x048000-0x057FFF the cartridge save. Reads the emulator's own arrays
 * directly (no bus access): going through the bus would make mGBA decide the save type is SRAM
 * the first time the save area is touched, which breaks Flash games. Call on the core thread. */
uint32_t gbab_internal_ra_read(struct mCore* core, uint32_t address, uint8_t* buffer, uint32_t count) {
	if (!core || !core->board || !buffer) {
		return 0;
	}
	struct GBA* gba = core->board;
	uint32_t done = 0;
	while (done < count) {
		uint32_t at = address + done;
		const uint8_t* base = NULL;
		uint32_t available = 0;
		if (at < 0x8000u) {
			if (gba->memory.iwram) {
				base = (const uint8_t*) gba->memory.iwram + at;
				available = 0x8000u - at;
			}
		} else if (at < 0x48000u) {
			if (gba->memory.wram) {
				base = (const uint8_t*) gba->memory.wram + (at - 0x8000u);
				available = 0x48000u - at;
			}
		} else if (at < 0x58000u) {
			const struct GBASavedata* save = &gba->memory.savedata;
			if (save->data && save->type != GBA_SAVEDATA_AUTODETECT && save->type != GBA_SAVEDATA_FORCE_NONE) {
				uint32_t offset = at - 0x48000u;
				uint32_t size = (uint32_t) GBASavedataSize(save);
				if (offset < size) {
					base = save->data + offset;
					available = size - offset;
				}
			}
		}
		if (!base || available == 0) {
			break;
		}
		uint32_t chunk = count - done;
		if (chunk > available) {
			chunk = available;
		}
		memcpy(buffer + done, base, chunk);
		done += chunk;
	}
	return done;
}
