# Exterior road generation — implementation stages

The world generator is not the chunk generator. Establish the seeded terrain layout and sample its horizontal surface metadata before creating road corridors. Chunk workers eventually consume a frozen road overlay; generating a road must never require generating all voxel chunks.

1. **World metadata and candidate corridors**: sample natural height and support on a bounded horizontal grid (at most 128 by 128 samples, minimum stride four). Build a deterministic cardinal graph with terrain-variation weights and screen broad voids and implausible height changes. This increment returns provisional corridor centers only.
2. **Detailed routing**: refine candidate corridors using actual per-column heights, natural passage orientation, required road width, 45-degree grade and a three-voxel local cut/fill limit. Search alternate corridors where necessary. Never interpret a coarse candidate as proof of physical accessibility. Distinguish an exhausted search budget from a proven disconnected land component.
3. **Network activation**: resolve stable portal and actual city access endpoints, allow shared segments and T/Y branches, activate and upgrade roads on the approved progression events. Keep future airport links separate from ground paths.
4. **Voxel overlay**: publish sparse immutable chunk edits, protect other terrain and structures, update affected loaded chunks and collisions. Server and Content Studio use the same plan.
5. **Acceptance**: deterministic routes across seeds and generation order, real physical traversal, seam and width validation, city gates, no unsupported void crossing, and explicitly requested visual evidence.

The coarse sampling resolution and weights are implementation defaults, not new gameplay rules. A coarse graph may miss a narrow land bridge or natural ramp, or fail to see a narrow gap. Its results are provisional. The next stages must refine and retry before reporting a required road as impossible. No roads are activated or rendered by this initial increment.
