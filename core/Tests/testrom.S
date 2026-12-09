@ Synthetic GBA ROM used to test the bridge. Not a game.
@
@ IWRAM (0x03000000) layout:
@   +0x00 u32  frame counter (incremented once per frame at scanline 100)
@   +0x04 u32  pressed keys (active high, 10 bits)
@   +0x10 u8   "game timer": +1 per frame (a cheat that rewrites it each frame
@              makes +0x11 constant)
@   +0x11 u8   copy of +0x10 after the increment
@   +0x20 u16 x4  SIOMULTI0..3 as seen after the last link step
@   +0x28 u32  number of completed link exchanges with a real peer
@   +0x2C u16  SIOCNT as read at the start of the last link step
@   +0x30 u32  last SIOMULTI0 seen by the slave path
@   +0x34 u32  link mode: 0 = off, 1 = polling (SELECT enters), 2 = serial
@              interrupt driven, like the real games (L enters). START leaves.
@   +0x300 u16[256]  log of every word received from the peer (master: the
@              slave's words, slave: the master's words), indexed by +0x28
@
@ VRAM (mode 3): pixel 0 = red (0x001F), pixel 1 = pressed keys.
@
@ SRAM (0x0E000000, the ROM carries the "SRAM_V113" marker): [3] = boot counter
@ (+1 every time the game starts; soft resets and restarts keep it), and while
@ R is held [0] = 0xA5 and [1] = 0x5A (a "game save" for the persistence tests).
@
@ Link: like a real game, the ROM only touches the serial port after the
@ player asks for it (SELECT or L = "enter the cable club", START = leave). Once in
@ link mode it waits until SIOCNT says everyone is ready (SD, bit 3), then every
@ frame it decides master/slave from SIOCNT as Pokemon Gen III does:
@ master = SD set and SI(slave, bit 2) clear. It sends
@ ((0xA + slave) << 12) | (frame & 0xFF).

	.syntax unified
	.arm

	.section .header, "ax"
	.global _start
_start:
	b       main
	.fill   156, 1, 0               @ logo area (not checked: 0x96 marker below)
	.ascii  "GBABTEST"
	.fill   4, 1, 0                 @ title: 12 bytes at 0xA0
	.ascii  "AGBT"                  @ game code at 0xAC
	.ascii  "01"                    @ maker code at 0xB0
	.byte   0x96                    @ fixed value at 0xB2
	.byte   0                       @ unit code
	.byte   0                       @ device type
	.fill   7, 1, 0                 @ reserved
	.byte   0                       @ version
	.byte   0                       @ header complement (patched by the build script)
	.fill   2, 1, 0

	.text
	.global main
main:
	ldr     r0, =0x04000000
	ldr     r4, =0x03000000
	mov     r1, #0x400
	orr     r1, r1, #3
	strh    r1, [r0]                @ DISPCNT: mode 3, BG2 on
	mov     r5, #0
	mov     r1, #0
	strb    r1, [r4, #0x10]

	ldr     r1, =0x0E000000         @ boot counter in the battery save
	ldrb    r2, [r1, #3]
	cmp     r2, #0xFF               @ blank SRAM reads as 0xFF
	moveq   r2, #0
	add     r2, r2, #1
	strb    r2, [r1, #3]

	ldr     r6, =0x04000128         @ &SIOCNT (link mode is entered with SELECT)

frame:
1:	ldrh    r1, [r0, #6]            @ wait for scanline 100
	cmp     r1, #100
	bne     1b

	add     r5, r5, #1
	str     r5, [r4]

	ldr     r2, =0x04000130         @ KEYINPUT (active low)
	ldrh    r1, [r2]
	mvn     r1, r1
	ldr     r3, =0x3FF
	and     r1, r1, r3
	str     r1, [r4, #4]

	ldr     r2, =0x06000000
	mov     r3, #0x1F
	strh    r3, [r2]
	strh    r1, [r2, #2]

	tst     r1, #0x100              @ R: write the marker into the battery save
	beq     5f
	ldr     r2, =0x0E000000
	mov     r3, #0xA5
	strb    r3, [r2]
	mov     r3, #0x5A
	strb    r3, [r2, #1]
5:
	ldrb    r1, [r4, #0x10]
	add     r1, r1, #1
	and     r1, r1, #0xFF
	strb    r1, [r4, #0x10]
	strb    r1, [r4, #0x11]

	@ ---- link ----
	ldr     r1, [r4, #0x34]         @ link mode flag
	cmp     r1, #0
	bne     link_on
	ldr     r1, [r4, #4]            @ keys
	tst     r1, #4                  @ SELECT: enter link mode (like opening the cable club)
	bne     enter_poll
	tst     r1, #0x200              @ L: same, but serial-interrupt driven like the games
	beq     link_done
	ldr     r2, =irq_handler
	ldr     r3, =0x03007FFC
	str     r2, [r3]                @ BIOS IRQ handler pointer
	ldr     r2, =0x04000200
	mov     r3, #0x80
	strh    r3, [r2]                @ IE = serial
	ldr     r2, =0x04000208
	mov     r3, #1
	strh    r3, [r2]                @ IME = 1
	ldr     r2, =0x04000134
	mov     r3, #0
	strh    r3, [r2]                @ RCNT = 0 (serial mode)
	mov     r1, #0x6000
	orr     r1, r1, #3
	strh    r1, [r6]                @ SIOCNT = multi-player, 115200 baud, IRQ on
	mov     r1, #2
	str     r1, [r4, #0x34]
	b       link_done
enter_poll:
	ldr     r2, =0x04000134
	mov     r1, #0
	strh    r1, [r2]                @ RCNT = 0 (serial mode)
	mov     r1, #0x2000
	orr     r1, r1, #3
	strh    r1, [r6]                @ SIOCNT = multi-player, 115200 baud, no IRQ
	mov     r1, #1
	str     r1, [r4, #0x34]
	b       link_done
link_on:
	ldr     r1, [r4, #4]
	tst     r1, #8                  @ START: leave link mode
	beq     link_run
	mov     r1, #0
	strh    r1, [r6]                @ SIOCNT = 0 -> normal mode
	ldr     r2, =0x04000208
	strh    r1, [r2]                @ IME = 0
	ldr     r2, =0x04000200
	strh    r1, [r2]                @ IE = 0
	str     r1, [r4, #0x34]
	str     r1, [r4, #0x28]
	str     r1, [r4, #0x30]
	b       link_done
link_run:
	ldrh    r7, [r6]
	strh    r7, [r4, #0x2C]
	tst     r7, #8                  @ SD: talk only once the link reports "everyone ready"
	beq     link_done
	lsr     r1, r7, #2
	and     r1, r1, #1              @ 1 = slave (SI), identifies the sender
	add     r1, r1, #0xA
	lsl     r1, r1, #12
	and     r3, r5, #0xFF
	orr     r1, r1, r3
	ldr     r2, =0x0400012A
	strh    r1, [r2]                @ SIOMLT_SEND
	and     r3, r7, #0xC
	cmp     r3, #8
	bne     slave_path

master_path:
	ldrh    r1, [r6]
	orr     r1, r1, #0x80
	strh    r1, [r6]                @ start transfer
	ldr     r3, [r4, #0x34]
	cmp     r3, #2
	beq     store_multi             @ interrupt mode: the handler logs the result
	ldr     r3, =0x20000
2:	ldrh    r1, [r6]
	tst     r1, #0x80
	beq     3f
	subs    r3, r3, #1
	bne     2b
3:	ldr     r2, =0x04000120
	ldrh    r1, [r2, #2]            @ SIOMULTI1 (the slave's word)
	ldr     r3, =0xFFFF
	cmp     r1, r3
	beq     store_multi
	ldr     r3, [r4, #0x28]
	and     r2, r3, #0xFF           @ log[count & 0xFF] = word
	lsl     r2, r2, #1
	add     r2, r2, r4
	add     r2, r2, #0x300
	strh    r1, [r2]
	add     r3, r3, #1
	str     r3, [r4, #0x28]
	b       store_multi

slave_path:
	ldr     r3, [r4, #0x34]
	cmp     r3, #2
	beq     store_multi             @ interrupt mode: the handler logs the result
	ldr     r2, =0x04000120
	ldrh    r1, [r2]                @ SIOMULTI0
	ldr     r3, =0xFFFF
	cmp     r1, r3
	beq     store_multi
	ldr     r3, [r4, #0x30]
	cmp     r1, r3
	beq     store_multi
	str     r1, [r4, #0x30]
	ldr     r3, [r4, #0x28]
	and     r2, r3, #0xFF           @ log[count & 0xFF] = word
	lsl     r2, r2, #1
	add     r2, r2, r4
	add     r2, r2, #0x300
	strh    r1, [r2]
	add     r3, r3, #1
	str     r3, [r4, #0x28]

store_multi:
	ldr     r2, =0x04000120
	ldrh    r1, [r2]
	strh    r1, [r4, #0x20]
	ldrh    r1, [r2, #2]
	strh    r1, [r4, #0x22]
	ldrh    r1, [r2, #4]
	strh    r1, [r4, #0x24]
	ldrh    r1, [r2, #6]
	strh    r1, [r4, #0x26]

link_done:
4:	ldrh    r1, [r0, #6]            @ leave scanline 100
	cmp     r1, #100
	beq     4b
	b       frame

	.ltorg

@ Serial interrupt (called by the BIOS through 0x03007FFC, r0-r3 are free):
@ logs the word received from the peer, like a game's serial callback.
	.global irq_handler
irq_handler:
	ldr     r0, =0x04000200
	ldr     r1, [r0]                @ IE | IF << 16
	lsr     r2, r1, #16
	and     r2, r2, r1              @ IF & IE
	strh    r2, [r0, #2]            @ acknowledge
	tst     r2, #0x80
	beq     irq_done
	ldr     r3, =0x04000128
	ldrh    r3, [r3]                @ SIOCNT
	ldr     r0, =0x04000120
	tst     r3, #4
	ldrheq  r1, [r0, #2]            @ master: the slave's word (SIOMULTI1)
	ldrhne  r1, [r0]                @ slave: the master's word (SIOMULTI0)
	ldr     r2, =0xFFFF
	cmp     r1, r2
	beq     irq_done
	ldr     r0, =0x03000000
	ldr     r3, [r0, #0x28]
	and     r2, r3, #0xFF
	lsl     r2, r2, #1
	add     r2, r2, r0
	add     r2, r2, #0x300
	strh    r1, [r2]
	add     r3, r3, #1
	str     r3, [r0, #0x28]
irq_done:
	bx      lr

	.ltorg

	.align  2
	.ascii  "SRAM_V113"
	.balign 4
