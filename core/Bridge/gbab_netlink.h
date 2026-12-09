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

#ifdef __cplusplus
}
#endif

#endif
