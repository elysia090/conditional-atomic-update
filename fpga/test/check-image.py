"""Compare all 524,288 live DP16KD INITVAL bits to an ordinary public balance image."""
import json
from pathlib import Path
import sys

packed = json.loads(Path(sys.argv[1]).read_text())["modules"]["ca_stripe_ingress"]["cells"]
rows = [int(s, 16) for s in Path(sys.argv[2]).read_text().splitlines()]
assert len(rows) == 8192 and all(0 <= s < 2**64 for s in rows)
planes = [packed[f"core.b[0].unit.store.mem.0.{p}"]["parameters"] for p in range(32)]
for k, row in enumerate(rows):
    # One physical 18-bit EBR row contains eight 2-bit words separated by parity
    # at bit 8; INITVAL packs 16 such rows in slots of 20 bits. Parity is not read.
    tag = f"INITVAL_{k // 128:02X}"
    lane = k % 8
    pos = 20 * ((k // 8) % 16) + 2 * lane + (lane >= 4)
    reconstructed = 0
    for p, plane in enumerate(planes):
        bits = plane[tag]
        assert len(bits) == 320
        fragment = bits[len(bits)-pos-2:len(bits)-pos]
        assert all(x in "01" for x in fragment), (p, k)
        reconstructed |= int(fragment, 2) << (2 * p)
    assert reconstructed == (2**64 - 1) ^ row, (k, reconstructed, row)
print("PASS: all 8192×64 live bits across 32 packed DP16KD match the complemented public balance image.")
