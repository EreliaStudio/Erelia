# Manage cities from the game console

Configure the game server environment variable `ERELIA_ADMIN_ACCOUNT_IDS` with comma-separated authenticated account IDs, not display names. An empty value disables administrative access. Restart the server after changing the setting.

```text
/cityManager help
/cityManager list [cityId]
/cityManager setLevel <buildingId> <level> [cityId]
/cityManager destroy <buildingId> [cityId]
```

The optional city ID is the world ID; it defaults to the caller's current world. Only unlocked worlds with the city feature are eligible. Building IDs are `guild-hall`, `forge`, `workshop` and `mage-tower` in the sample catalog. Levels are positive and must exist in the catalog; use destroy rather than level zero. Administration bypasses costs and level prerequisites, but other buildings require a Hall to exist. Remove other buildings before deleting the Hall; the command never silently deletes other buildings. Upgrades and downgrades keep the parcel. Destroy releases the parcel. Errors do not mutate saved state.

Commands persist state on the authoritative server. Changed chunks and their collision meshes are regenerated and streamed to current observers; reconnecting clients receive the persisted town. Destruction restores natural terrain where no remaining parcel or city infrastructure requires it.

The Guild Hall reserves a 32 × 32 horizontal voxel parcel. Each other building reserves 16 × 16. Version-one city state is migrated transactionally by shrinking the old parcels around their existing centers; building levels and existing centers are preserved. Previously spread-out towns are not rearranged.
