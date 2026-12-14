# Configure city progression per world

City definition files in `content/cities/` own the building catalog, contiguous levels, costs, prerequisites, prefab variants, interactions and wall assets. A world template can choose one with `"city_definition": "cities/smithing.json"`. Omission retains `cities/default.json`. Its optional city prefab overrides still apply.

The server policy may additionally map explicit city floor IDs to catalogs, without changing deterministic terrain selection:

```json
"city_definitions": {
  "world-1": "cities/smithing.json",
  "world-4": "cities/arcane.json"
}
```

Only floors that contain cities under the configured cadence can be mapped. A floor-specific catalog overrides the template catalog and its prefab overrides. Both fields are editable in the Worlds tab. The selected catalog is included in the persisted floor plan; changing the server policy requires a new database under the existing persistence contract. Do not edit an existing catalog incompatibly with saved city levels.

The sample smithing and arcane catalogs illustrate Guild Hall level 4 and specialized Forge or Mage Tower level 4 respectively, while the other services stay at level 2. Levels 3 and 4 temporarily reuse level-2 visual assets and wall modules. The official sample policy and default catalog are unchanged. The server rejects unavailable levels for players and administrators. Non-Hall player construction still requires the corresponding Hall level. Exclusive recipes and resource processing are not implemented yet.
