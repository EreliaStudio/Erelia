# Configure modular city prefabs

World templates accept an optional `city_prefabs` object. Omitted entries use the default city catalog. Building keys identify the existing gameplay catalog; each level supplies an array of prefab references. Overrides must provide all levels of that building. Wall levels follow the Guild Hall level. Individual wall module lists can be overridden independently.

```json
{
  "city_prefabs": {
    "buildings": {
      "forge": [
        ["prefabs/city-forge-1.json"],
        ["prefabs/city-forge-2.json"]
      ]
    },
    "walls": [
      {
        "straight": [
          "prefabs/city-wall-straight-1-a.json",
          "prefabs/city-wall-straight-1-b.json"
        ]
      }
    ]
  }
}
```

All wall assets have ground-level centered anchors. A corner is 5 × 5 with arms toward +X and +Z. Straight sections are 7 × 3 along X; joints are 1 × 3 and fill unmatched lengths. Gates are 7 × 3 and reserve five clear columns and four clear vertical voxels, with a lintel above. Rotations use the existing prefab rotation contract. Each variant must preserve the module's solid centerline and the gate opening. The generator chooses variants deterministically from the world seed and module coordinates. Building variants use the seed and building ID. Existing world files without overrides remain valid.
