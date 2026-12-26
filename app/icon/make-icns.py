#!/usr/bin/env python3
"""Turns goose.svg into PowerHonk.icns, in the formats Mac OS X 10.4 reads.

Needs rsvg-convert and ImageMagick. The result is committed, so this only has to
be run after changing the drawing."""
import os
import struct
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
# size: colour type, mask type
KINDS = {16: (b"is32", b"s8mk"), 32: (b"il32", b"l8mk"), 48: (b"ih32", b"h8mk"), 128: (b"it32", b"t8mk")}


def pack(data):
    """Apple's run-length scheme: n < 128 is n + 1 literals, else n - 125 repeats."""
    out, lit, i = bytearray(), bytearray(), 0

    def flush():
        while lit:
            part = lit[:128]
            del lit[:128]
            out.append(len(part) - 1)
            out.extend(part)

    while i < len(data):
        run = 1
        while run < 130 and i + run < len(data) and data[i + run] == data[i]:
            run += 1
        if run >= 3:
            flush()
            out += bytes((run + 125, data[i]))
        else:
            lit += data[i:i + run]
        i += run
    flush()
    return bytes(out)


def unpack(data, size):
    out, i = bytearray(), 0
    while len(out) < size:
        n = data[i]
        if n < 128:
            out += data[i + 1:i + n + 2]
            i += n + 2
        else:
            out += data[i + 1:i + 2] * (n - 125)
            i += 2
    assert i == len(data) and len(out) == size
    return bytes(out)


body = b""
for size, (colour, mask) in KINDS.items():
    png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), os.path.join(HERE, "goose.svg")],
                         check=True, stdout=subprocess.PIPE).stdout
    rgba = subprocess.run(["magick", "png:-", "-depth", "8", "rgba:-"], input=png,
                          check=True, stdout=subprocess.PIPE).stdout
    assert len(rgba) == size * size * 4
    planes = b"\0\0\0\0" if colour == b"it32" else b""
    for c in range(3):
        packed = pack(rgba[c::4])
        assert unpack(packed, size * size) == rgba[c::4]
        planes += packed
    for kind, data in ((colour, planes), (mask, rgba[3::4])):
        body += kind + struct.pack(">I", len(data) + 8) + data

with open(os.path.join(HERE, "PowerHonk.icns"), "wb") as f:
    f.write(b"icns" + struct.pack(">I", len(body) + 8) + body)
