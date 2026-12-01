#!/usr/bin/env python3
"""Builds Tests/testrom.S into a valid GBA ROM (needs clang + ld.lld + llvm-objcopy).

usage: make_test_rom.py <output.gba> [--title NAME] [--code CODE]
"""
import argparse
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "Tests", "testrom.S")

LD_SCRIPT = """ENTRY(_start)
SECTIONS {
  . = 0x08000000;
  .text : { *(.header) *(.text*) *(.rodata*) *(.data*) }
  /DISCARD/ : { *(.ARM.attributes) *(.comment) }
}
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--title", default="GBABTEST")
    ap.add_argument("--code", default="AGBT")
    args = ap.parse_args()
    if len(args.title) > 12 or len(args.code) != 4:
        sys.exit("title <= 12 chars, code exactly 4 chars")

    with tempfile.TemporaryDirectory() as tmp:
        obj = os.path.join(tmp, "t.o")
        elf = os.path.join(tmp, "t.elf")
        raw = os.path.join(tmp, "t.bin")
        ld = os.path.join(tmp, "t.ld")
        open(ld, "w").write(LD_SCRIPT)
        subprocess.check_call(["clang", "--target=armv4t-none-eabi", "-marm", "-c", "-x", "assembler", SRC, "-o", obj])
        subprocess.check_call(["ld.lld", "-T", ld, "-o", elf, obj])
        subprocess.check_call(["llvm-objcopy", "-O", "binary", elf, raw])
        rom = bytearray(open(raw, "rb").read())

    if len(rom) < 0xC0:
        sys.exit("ROM smaller than a GBA header")
    rom[0xA0:0xAC] = args.title.encode("ascii").ljust(12, b"\0")
    rom[0xAC:0xB0] = args.code.encode("ascii")
    chk = 0
    for b in rom[0xA0:0xBD]:
        chk = (chk - b) & 0xFF
    rom[0xBD] = (chk - 0x19) & 0xFF
    rom.extend(b"\0" * ((-len(rom)) % 0x1000 or 0))
    if len(rom) < 0x1000:
        rom.extend(b"\0" * (0x1000 - len(rom)))
    open(args.out, "wb").write(rom)
    print("wrote %s (%d bytes)" % (args.out, len(rom)))


if __name__ == "__main__":
    main()
