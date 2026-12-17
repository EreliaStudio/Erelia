"""Rebuild the editable exterior prefabs with the same trigger as the room kit."""
import json
from pathlib import Path

PREFABS = Path(__file__).resolve().parents[1] / "content" / "prefabs"
STONE, WOOD, CAP = "stone-block", "wood-block", "stone-slab"


def build(name, side):
    grand = side == 64
    mid = side // 2
    gate = json.loads((PREFABS / "dungeon-gate.json").read_text())
    cells = {}

    def put(x, y, z, voxel=STONE, orientation=0):
        cells[x, y, z] = (voxel, orientation)

    def ring(x, z, radius):
        for i in range(-radius, radius):
            yield x + i, z - radius
            yield x + radius, z + i
            yield x - i, z + radius
            yield x - radius, z - i

    def tower(x, z, r, h, roof):
        for px, pz in ring(x, z, r):
            # Leave narrow arrow slits on all four faces.
            for y in range(1, h):
                if (px == x or pz == z) and y in (h - 4, h - 3):
                    continue
                put(px, y, pz, WOOD if y == h - 1 else STONE)
        for dx in range(-r - 1, r + 2):
            for dz in range(-r - 1, r + 2):
                distance = max(abs(dx), abs(dz))
                if distance <= r:
                    put(x + dx, h, z + dz)
                if distance == r + 1 and (dx + dz) % 2 == 0:
                    put(x + dx, h - 1, z + dz, WOOD)
        for px, pz in ring(x, z, r + 1):
            put(px, h, pz)
            if not roof and (px + pz) % 2 == 0:
                put(px, h + 1, pz)
        if roof:
            for i in range(r + 1):
                for px, pz in ring(x, z, r + 1 - i):
                    put(px, h + 1 + i, pz, WOOD)
            put(x, h + r + 2, z, WOOD)
            put(x, h + r + 3, z, CAP)

    wall = 7 if grand else 4
    r = 4 if grand else 2
    left, right = r + 1, side - r - 2
    # Distinct outer parapet, timber gallery and crenellated gatehouse.
    for i in range(left, right + 1):
        for x, z, dx, dz in [(i, left, 0, 1), (i, right, 0, -1),
                              (left, i, 1, 0), (right, i, -1, 0)]:
            if z == left and abs(x - mid) <= 3:
                continue
            for y in range(1, wall + 1):
                put(x, y, z, WOOD if not grand and y > 2 else STONE)
            if i % 2 == 0:
                put(x, wall + 1, z, STONE if grand else WOOD)
            put(x + dx, wall - 1, z + dz, WOOD)
            if i % 4 == 0:
                for y in range(1, wall - 1):
                    put(x + dx, y, z + dz, WOOD)
    for x in (left, right):
        for z in (left, right):
            tower(x, z, r, wall + (6 if grand else 4), z == right)
    for sign in (-1, 1):
        tower(mid + sign * (8 if grand else 6), left, r - 1 if grand else r, wall + 3, False)
    for dx in range(-4, 5):
        for z in range(left - 1, left + 2):
            for y in range(1, wall + 4):
                if y >= wall + 2 - max(0, abs(dx) - 1) or abs(dx) == 4:
                    put(mid + dx, y, z, WOOD if z == left and y == wall + 2 else STONE)
        if dx % 2 == 0:
            put(mid + dx, wall + 4, left - 1)

    # The portal faces the courtyard. The central aisle is three cells wide.
    for z in range(mid):
        for dx in (-2, 2):
            put(mid + dx, 0, z, WOOD)
    for x in (mid - 3, mid + 3):
        for y in range(1, 7):
            put(x, y, mid)
            if y <= 3:
                put(x, y, mid - 1)
        put(x, 7, mid, CAP)
    for dx in range(-2, 3):
        put(mid + dx, 6, mid, WOOD)
    for cell in gate["cells"]:
        x, y, z = cell["position"]
        put(mid + x - 3, y, mid + z - 3, Path(cell["voxel"]).stem, cell["orientation"])

    # A contrasting surround makes the translucent doorway readable against stone.
    for sign in (-1, 1):
        for y in range(1, 6):
            put(mid + sign * 2, y, mid - 1, WOOD)
        put(mid + sign * 3, 5, mid - 1, CAP)
    for dx in range(-2, 3):
        put(mid + dx, 5, mid - 1, WOOD)
    put(mid, 6, mid - 1)
    put(mid, 7, mid - 1, CAP)

    # Rear keep with recessed windows, timber eaves and a stepped ridge roof.
    half = 10 if grand else 5
    depth = 11 if grand else 5
    front = mid + (8 if grand else 4)
    high = 15 if grand else 7
    for dx in range(-half, half + 1):
        for dz in range(depth + 1):
            x, z = mid + dx, front + dz
            if abs(dx) != half and dz not in (0, depth):
                continue
            for y in range(1, high + 1):
                if dz == 0 and abs(dx) <= 1 and y < 5:
                    continue
                if dx % 4 == 0 and y % 6 in (3, 4) and y > 5:
                    continue
                put(x, y, z, WOOD if y % 6 == 0 or y == high else STONE)
    for i in range((depth + 3) // 2):
        for dx in range(-half - 1, half + 2):
            for dz in (i - 1, depth - i + 1):
                put(mid + dx, high + i + 1, front + dz, WOOD)
        for dx in (-half, half):
            for dz in range(i, depth - i + 1):
                put(mid + dx, high + i + 1, front + dz)
    if grand:
        for sign in (-1, 1):
            tower(mid + sign * 12, front, 3, 19, True)
            tower(mid + sign * 12, front + depth, 3, 17, False)
            tower(left if sign < 0 else right, mid, 3, 11, False)
            # Pairs of low arcades facing the approach to the portal.
            for dz in range(0, 18):
                for dx in range(9, 14):
                    x, z = mid + sign * dx, mid - 18 + dz
                    put(x, 5, z, WOOD)
                    if dx in (9, 13) and dz % 4 == 0:
                        for y in range(1, 5):
                            put(x, y, z)
    assert all(0 <= x < side and 0 <= z < side for x, y, z in cells)
    data = {"version": 1, "id": name, "size": [side, max(y for x, y, z in cells) + 1, side],
            "anchor": [mid, 1, mid], "markers": {"arrival": [mid, 1, mid - 2], "entrance": [mid, 1, 0]},
            "cells": [{"position": xyz, "voxel": f"voxels/{voxel}.json", "orientation": turn}
                      for xyz, (voxel, turn) in sorted(cells.items())]}
    (PREFABS / f"{name}.json").write_text(json.dumps(data, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    build("dungeon-fort", 32)
    build("dungeon-castle", 64)
