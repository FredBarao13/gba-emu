#include "gbab_netlink.h"

#include <mgba/core/timing.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/io.h>
#include <mgba/internal/gba/sio.h>

#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/*
 * Wire protocol: fixed 8-byte messages, little endian.
 *   [0] type  [1] aux  [2..3] data (u16)  [4..7] seq (u32)
 *
 *   HELLO  aux = sender's role, data = protocol version
 *   MODE   aux = sender's SIO mode (0xFF = unknown)
 *   REQ    master -> slave: a multi-play transfer started.
 *          data = master's SIOMLT_SEND
 *   RESP   slave -> master: aux = 0 ok / 1 slave not in multi-play mode,
 *          data = slave's SIOMLT_SEND
 *   BYE    sender is going away
 * The transport must deliver messages reliably and in order.
 *
 * Timing model. The two devices run in real time on their own threads.
 *  - The slave answers a REQ the next time its poll event fires on its own
 *    core thread (so core state is only ever touched on the core's thread).
 *  - The master finishes its transfer by waiting up to `waitMs` for the
 *    slave's answer. If it arrives in time the exchange is exactly what a
 *    cable would give. If the link is slower than that, the master does not
 *    stall the emulation: it completes the transfer without slave data
 *    (0xFFFF, "slave silent") and the slave's answer is queued and handed to
 *    the *next* transfer. Answers are consumed strictly once and in order, so
 *    the slave's word stream is never duplicated or reordered, only delayed.
 */

#define NL_PROTO_VERSION 1
#define NL_PKT_LEN 8
#define NL_POLL_INTERVAL 2048
#define NL_SLAVE_GAP 16384  /* ~1 ms of emulated time for the slave's IRQ handler */
#define NL_FIFO 16
#define NL_DEAD_MS 1500     /* no answer at all for this long => link lost */
#define NL_DEFAULT_WAIT_MS 8
#define NL_DRIVER_ID 0x4B4C4E47

enum {
	PKT_HELLO = 1,
	PKT_MODE = 2,
	PKT_REQ = 3,
	PKT_RESP = 4,
	PKT_BYE = 5,
};

struct NLWord {
	uint16_t data;
	bool valid;
};

struct GBABNetLink {
	struct GBASIODriver d; /* must stay first */

	int role;
	GBABNetSend send;
	void* sendCtx;

	pthread_mutex_t mutex;
	pthread_cond_t cond;

	volatile int status;
	int localMode;
	int remoteMode;
	bool shutdown;
	int waitMs;

	/* master */
	uint16_t masterSend;
	bool reqSent;               /* a REQ was sent for the transfer in flight */
	int outstanding;            /* REQs sent and not answered yet */
	int64_t progressMs;         /* last RESP, or when `outstanding` left 0 */
	struct NLWord resp[NL_FIFO];
	int respHead, respCount;

	/* slave */
	uint16_t reqQ[NL_FIFO];
	int reqHead, reqCount;
	bool slaveBusy;
	uint16_t slaveData[4];
	int32_t lastFinish;
	bool haveFinish;

	struct mTimingEvent pollEvent;
};

static int64_t _nowMs(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void _deadlineIn(struct timespec* ts, int ms) {
	clock_gettime(CLOCK_REALTIME, ts);
	ts->tv_sec += ms / 1000;
	ts->tv_nsec += (long) (ms % 1000) * 1000000L;
	if (ts->tv_nsec >= 1000000000L) {
		ts->tv_sec += 1;
		ts->tv_nsec -= 1000000000L;
	}
}

static void _pack(uint8_t* b, uint8_t type, uint8_t aux, uint16_t data, uint32_t seq) {
	b[0] = type;
	b[1] = aux;
	b[2] = data & 0xFF;
	b[3] = (data >> 8) & 0xFF;
	b[4] = seq & 0xFF;
	b[5] = (seq >> 8) & 0xFF;
	b[6] = (seq >> 16) & 0xFF;
	b[7] = (seq >> 24) & 0xFF;
}

/* Never call with n->mutex held: the transport may re-enter Receive. */
static void _emit(struct GBABNetLink* n, uint8_t type, uint8_t aux, uint16_t data) {
	if (!n->send) {
		return;
	}
	uint8_t buf[NL_PKT_LEN];
	_pack(buf, type, aux, data, 0);
	n->send(n->sendCtx, buf, NL_PKT_LEN);
}

static void _clearQueues(struct GBABNetLink* n) {
	n->respHead = n->respCount = 0;
	n->reqHead = n->reqCount = 0;
	n->outstanding = 0;
	n->reqSent = false;
}

/* Mirrors what mGBA's own lockstep driver keeps in SIOCNT/RCNT: Ready (SD),
 * Slave (SI) and the player ID. mGBA preserves those bits across SIOCNT
 * writes, so the driver has to maintain them; Pokémon decides master/slave
 * from SD + SI + ID. Core thread only, n->mutex held. */
static void _updateReady(struct GBABNetLink* n) {
	struct GBASIO* sio = n->d.p;
	if (!sio || n->localMode != GBA_SIO_MULTI) {
		return;
	}
	bool connected = n->status == GBAB_NL_CONNECTED;
	bool ready = connected && n->remoteMode == GBA_SIO_MULTI;
	sio->siocnt = GBASIOMultiplayerSetReady(sio->siocnt, ready);
	sio->siocnt = GBASIOMultiplayerSetId(sio->siocnt, n->role);
	sio->siocnt = GBASIOMultiplayerSetSlave(sio->siocnt, n->role || !connected);
	sio->rcnt = GBASIORegisterRCNTSetSd(sio->rcnt, ready);
}

static void _schedulePoll(struct GBABNetLink* n, int32_t when) {
	struct GBASIO* sio = n->d.p;
	if (!sio || !sio->p) {
		return;
	}
	mTimingDeschedule(&sio->p->timing, &n->pollEvent);
	mTimingSchedule(&sio->p->timing, &n->pollEvent, when);
}

static void _pollEvent(struct mTiming* timing, void* context, uint32_t cyclesLate) {
	struct GBABNetLink* n = context;
	struct GBASIO* sio = n->d.p;
	bool reply = false;
	uint16_t replyData = 0;
	uint8_t replyAux = 0;

	pthread_mutex_lock(&n->mutex);
	_updateReady(n);
	if (n->role == 1 && n->reqCount > 0 && !n->slaveBusy) {
		int32_t now = mTimingCurrentTime(timing);
		bool gapOk = !n->haveFinish || (now - n->lastFinish) >= NL_SLAVE_GAP;
		if (gapOk) {
			uint16_t masterData = n->reqQ[n->reqHead];
			n->reqHead = (n->reqHead + 1) % NL_FIFO;
			--n->reqCount;
			reply = true;
			if (n->localMode != GBA_SIO_MULTI || n->status != GBAB_NL_CONNECTED) {
				replyAux = 1;
				replyData = 0xFFFF;
			} else {
				uint16_t own = sio->p->memory.io[GBA_REG(SIOMLT_SEND)];
				n->slaveData[0] = masterData;
				n->slaveData[1] = own;
				n->slaveData[2] = 0xFFFF;
				n->slaveData[3] = 0xFFFF;
				n->slaveBusy = true;
				sio->siocnt = GBASIOMultiplayerFillBusy(sio->siocnt);
				mTimingDeschedule(timing, &sio->completeEvent);
				mTimingSchedule(timing, &sio->completeEvent, GBASIOTransferCycles(GBA_SIO_MULTI, sio->siocnt, 1));
				replyData = own;
			}
		}
	}
	pthread_mutex_unlock(&n->mutex);

	if (reply) {
		_emit(n, PKT_RESP, replyAux, replyData);
	}
	/* Reschedule relative to now; a late callback must not stack events. */
	int32_t next = NL_POLL_INTERVAL - (int32_t) cyclesLate;
	if (next < 64) {
		next = 64;
	}
	mTimingSchedule(timing, &n->pollEvent, next);
}

/* ---- GBASIODriver callbacks (all run on the core thread) ---- */

static bool _init(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	pthread_mutex_lock(&n->mutex);
	n->localMode = d->p ? (int) d->p->mode : -1;
	_updateReady(n);
	pthread_mutex_unlock(&n->mutex);
	_schedulePoll(n, NL_POLL_INTERVAL);
	return true;
}

static void _deinit(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	struct GBASIO* sio = d->p;
	if (sio && sio->p) {
		mTimingDeschedule(&sio->p->timing, &n->pollEvent);
	}
	/* Leave the port as a lone console would see it. */
	pthread_mutex_lock(&n->mutex);
	if (sio && n->localMode == GBA_SIO_MULTI) {
		sio->siocnt = GBASIOMultiplayerSetReady(sio->siocnt, false);
		sio->siocnt = GBASIOMultiplayerSetId(sio->siocnt, 0);
		sio->siocnt = GBASIOMultiplayerSetSlave(sio->siocnt, true);
		sio->rcnt = GBASIORegisterRCNTSetSd(sio->rcnt, false);
	}
	pthread_mutex_unlock(&n->mutex);
}

static void _reset(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	pthread_mutex_lock(&n->mutex);
	n->localMode = -1;
	n->slaveBusy = false;
	n->haveFinish = false;
	_clearQueues(n);
	pthread_cond_broadcast(&n->cond);
	pthread_mutex_unlock(&n->mutex);
	if (d->p && d->p->p && !mTimingIsScheduled(&d->p->p->timing, &n->pollEvent)) {
		mTimingSchedule(&d->p->p->timing, &n->pollEvent, NL_POLL_INTERVAL);
	}
}

static uint32_t _driverId(const struct GBASIODriver* d) {
	(void) d;
	return NL_DRIVER_ID;
}

static bool _loadState(struct GBASIODriver* d, const void* state, size_t size) {
	(void) d;
	(void) state;
	(void) size;
	return false;
}

static void _saveState(struct GBASIODriver* d, void** state, size_t* size) {
	(void) d;
	*state = NULL;
	*size = 0;
}

static void _setMode(struct GBASIODriver* d, enum GBASIOMode mode) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	pthread_mutex_lock(&n->mutex);
	n->localMode = (int) mode;
	_updateReady(n);
	pthread_mutex_unlock(&n->mutex);
	_emit(n, PKT_MODE, (uint8_t) mode, 0);
}

static bool _handlesMode(struct GBASIODriver* d, enum GBASIOMode mode) {
	(void) d;
	return mode == GBA_SIO_MULTI;
}

static int _connectedDevices(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	return n->status == GBAB_NL_CONNECTED ? 1 : 0;
}

static int _deviceId(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	return n->role;
}

static uint16_t _writeSIOCNT(struct GBASIODriver* d, uint16_t value) {
	(void) d;
	return value;
}

static uint16_t _writeRCNT(struct GBASIODriver* d, uint16_t value) {
	(void) d;
	return value;
}

/* Master only (mGBA never calls start for id != 0). Returning true lets mGBA
 * schedule the completion event itself. */
static bool _start(struct GBASIODriver* d) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	struct GBASIO* sio = d->p;
	if (sio->mode != GBA_SIO_MULTI || n->role != 0) {
		return true;
	}
	uint16_t own = sio->p->memory.io[GBA_REG(SIOMLT_SEND)];
	bool send = false;

	pthread_mutex_lock(&n->mutex);
	n->masterSend = own;
	n->reqSent = false;
	if (n->status == GBAB_NL_CONNECTED && n->remoteMode == GBA_SIO_MULTI) {
		if (n->outstanding == 0) {
			n->progressMs = _nowMs();
		}
		++n->outstanding;
		n->reqSent = true;
		send = true;
	}
	pthread_mutex_unlock(&n->mutex);

	if (send) {
		_emit(n, PKT_REQ, 0, own);
	}
	return true;
}

static void _finishMultiplayer(struct GBASIODriver* d, uint16_t data[4]) {
	struct GBABNetLink* n = (struct GBABNetLink*) d;
	struct GBASIO* sio = d->p;
	int i;
	pthread_mutex_lock(&n->mutex);
	if (n->role == 0) {
		data[0] = n->masterSend;
		for (i = 1; i < 4; ++i) {
			data[i] = 0xFFFF;
		}
		if (n->reqSent) {
			n->reqSent = false;
			if (n->respCount == 0 && n->waitMs > 0) {
				struct timespec deadline;
				_deadlineIn(&deadline, n->waitMs);
				while (n->respCount == 0 && !n->shutdown && n->status == GBAB_NL_CONNECTED) {
					if (pthread_cond_timedwait(&n->cond, &n->mutex, &deadline) == ETIMEDOUT) {
						break;
					}
				}
			}
			if (n->respCount > 0) {
				struct NLWord w = n->resp[n->respHead];
				n->respHead = (n->respHead + 1) % NL_FIFO;
				--n->respCount;
				if (w.valid) {
					data[1] = w.data;
				}
			} else if (n->status == GBAB_NL_CONNECTED && n->outstanding > 0 &&
			           _nowMs() - n->progressMs > NL_DEAD_MS) {
				n->status = GBAB_NL_LOST;
				_updateReady(n);
			}
		}
	} else if (n->slaveBusy) {
		memcpy(data, n->slaveData, sizeof(n->slaveData));
		n->slaveBusy = false;
		n->lastFinish = mTimingCurrentTime(&sio->p->timing);
		n->haveFinish = true;
	} else {
		for (i = 0; i < 4; ++i) {
			data[i] = 0xFFFF;
		}
	}
	pthread_mutex_unlock(&n->mutex);
}

/* ---- public API ---- */

struct GBABNetLink* GBABNetLinkCreate(int role, GBABNetSend send, void* ctx) {
	struct GBABNetLink* n = calloc(1, sizeof(*n));
	if (!n) {
		return NULL;
	}
	n->role = role ? 1 : 0;
	n->send = send;
	n->sendCtx = ctx;
	n->status = GBAB_NL_WAITING;
	n->localMode = -1;
	n->remoteMode = -1;
	n->waitMs = NL_DEFAULT_WAIT_MS;
	pthread_mutex_init(&n->mutex, NULL);
	pthread_cond_init(&n->cond, NULL);

	n->d.init = _init;
	n->d.deinit = _deinit;
	n->d.reset = _reset;
	n->d.driverId = _driverId;
	n->d.loadState = _loadState;
	n->d.saveState = _saveState;
	n->d.setMode = _setMode;
	n->d.handlesMode = _handlesMode;
	n->d.connectedDevices = _connectedDevices;
	n->d.deviceId = _deviceId;
	n->d.writeSIOCNT = _writeSIOCNT;
	n->d.writeRCNT = _writeRCNT;
	n->d.start = _start;
	n->d.finishMultiplayer = _finishMultiplayer;
	n->d.finishNormal8 = NULL;
	n->d.finishNormal32 = NULL;

	n->pollEvent.context = n;
	n->pollEvent.callback = _pollEvent;
	n->pollEvent.name = "GBAB NetLink Poll";
	n->pollEvent.priority = 0x80;
	return n;
}

struct GBASIODriver* GBABNetLinkDriver(struct GBABNetLink* n) {
	return &n->d;
}

void GBABNetLinkSetWaitMs(struct GBABNetLink* n, int ms) {
	if (!n) {
		return;
	}
	if (ms < 0) {
		ms = 0;
	}
	if (ms > 100) {
		ms = 100;
	}
	pthread_mutex_lock(&n->mutex);
	n->waitMs = ms;
	pthread_mutex_unlock(&n->mutex);
}

void GBABNetLinkHello(struct GBABNetLink* n) {
	_emit(n, PKT_HELLO, (uint8_t) n->role, NL_PROTO_VERSION);
}

void GBABNetLinkReceive(struct GBABNetLink* n, const uint8_t* b, size_t len) {
	if (!n || !b || len < NL_PKT_LEN) {
		return;
	}
	uint8_t type = b[0];
	uint8_t aux = b[1];
	uint16_t data = (uint16_t) (b[2] | (b[3] << 8));

	bool replyHello = false;
	uint8_t modeToSend = 0xFF;

	pthread_mutex_lock(&n->mutex);
	switch (type) {
	case PKT_HELLO:
		if (aux == (uint8_t) n->role || data != NL_PROTO_VERSION) {
			/* Two masters, two slaves, or incompatible versions. */
			n->status = GBAB_NL_LOST;
		} else if (n->status == GBAB_NL_WAITING) {
			n->status = GBAB_NL_CONNECTED;
			n->progressMs = _nowMs();
			replyHello = true;
			modeToSend = (uint8_t) n->localMode;
		}
		break;
	case PKT_MODE:
		n->remoteMode = aux == 0xFF ? -1 : (int) (int8_t) aux;
		break;
	case PKT_REQ:
		if (n->role == 1 && n->status == GBAB_NL_CONNECTED && n->reqCount < NL_FIFO) {
			n->reqQ[(n->reqHead + n->reqCount) % NL_FIFO] = data;
			++n->reqCount;
		}
		break;
	case PKT_RESP:
		if (n->role == 0 && n->outstanding > 0) {
			--n->outstanding;
			n->progressMs = _nowMs();
			if (n->respCount == NL_FIFO) { /* overflow: drop the oldest */
				n->respHead = (n->respHead + 1) % NL_FIFO;
				--n->respCount;
			}
			struct NLWord* w = &n->resp[(n->respHead + n->respCount) % NL_FIFO];
			w->data = data;
			w->valid = aux == 0;
			++n->respCount;
		}
		break;
	case PKT_BYE:
		n->status = GBAB_NL_LOST;
		n->remoteMode = -1;
		_clearQueues(n);
		break;
	default:
		break;
	}
	pthread_cond_broadcast(&n->cond);
	pthread_mutex_unlock(&n->mutex);

	if (replyHello) {
		_emit(n, PKT_HELLO, (uint8_t) n->role, NL_PROTO_VERSION);
		_emit(n, PKT_MODE, modeToSend, 0);
	}
}

void GBABNetLinkShutdown(struct GBABNetLink* n) {
	if (!n) {
		return;
	}
	pthread_mutex_lock(&n->mutex);
	bool wasConnected = n->status == GBAB_NL_CONNECTED;
	n->shutdown = true;
	n->status = GBAB_NL_LOST;
	_clearQueues(n);
	pthread_cond_broadcast(&n->cond);
	pthread_mutex_unlock(&n->mutex);
	if (wasConnected) {
		_emit(n, PKT_BYE, 0, 0);
	}
}

void GBABNetLinkDestroy(struct GBABNetLink* n) {
	if (!n) {
		return;
	}
	pthread_mutex_destroy(&n->mutex);
	pthread_cond_destroy(&n->cond);
	free(n);
}

int GBABNetLinkStatus(struct GBABNetLink* n) {
	return n ? n->status : GBAB_NL_LOST;
}
