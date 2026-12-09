/* Network SIO (link cable) driver for mGBA: one master (player 1) and one
 * slave (player 2) on two different devices, in MULTI (multi-play) mode,
 * which is what Pokémon Gen III trading uses.
 *
 * The transport (MultipeerConnectivity, TCP, a pipe in tests...) is supplied
 * by the caller through the send callback.
 */
#ifndef GBAB_NETLINK_H
#define GBAB_NETLINK_H

#include <stddef.h>
#include <stdint.h>

#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/sio.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*GBABNetSend)(void* ctx, const uint8_t* data, size_t len);

struct GBABNetLink;

enum {
	GBAB_NL_WAITING = 0,
	GBAB_NL_CONNECTED = 1,
	GBAB_NL_LOST = 2,
};

/* Counters since the driver was created. Safe to read from any thread. */
struct GBABNetLinkStats {
	uint32_t reqSent;        /* master: transfers announced to the slave */
	uint32_t reqReceived;    /* slave: transfers announced by the master */
	uint32_t respSent;       /* slave: answers sent */
	uint32_t respReceived;   /* master: answers received */
	uint32_t reqDropped;     /* slave: queue overflow, master words lost */
	uint32_t respDropped;    /* master: queue overflow, slave words lost */
	uint32_t reqUnanswered;  /* master: requests the slave skipped (seen from the sequence numbers) */
	uint32_t silent;         /* master: transfers that completed without the slave's word */
	int32_t rttMs;           /* master: smoothed request -> answer time, -1 = not measured */
	int32_t backlog;         /* master: answers waiting for the next transfer; slave: requests waiting */
	int32_t maxBacklog;      /* highest `backlog` seen */
};

/* role: 0 = master, 1 = slave */
struct GBABNetLink* GBABNetLinkCreate(int role, GBABNetSend send, void* ctx);
struct GBASIODriver* GBABNetLinkDriver(struct GBABNetLink* n);

/* Master only: how long (ms) a transfer may wait for the slave's answer
 * before completing without it. 0..100, default 8. */
void GBABNetLinkSetWaitMs(struct GBABNetLink* n, int ms);

/* Announce ourselves to the peer. Call after the transport is usable. */
void GBABNetLinkHello(struct GBABNetLink* n);
/* Feed one received message. Any thread. */
void GBABNetLinkReceive(struct GBABNetLink* n, const uint8_t* data, size_t len);
/* Wake anyone blocked on the peer, mark the link lost and tell the peer.
 * Call before detaching the driver from the core. */
void GBABNetLinkShutdown(struct GBABNetLink* n);
/* Only after the driver is detached from the core. */
void GBABNetLinkDestroy(struct GBABNetLink* n);

int GBABNetLinkStatus(struct GBABNetLink* n);
void GBABNetLinkGetStats(struct GBABNetLink* n, struct GBABNetLinkStats* out);

#ifdef __cplusplus
}
#endif

#endif
