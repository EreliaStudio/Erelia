# Manage cities from the game console

Configure the game server environment variable `ERELIA_ADMIN_ACCOUNT_IDS` with comma-separated authenticated account IDs, not display names. An empty value disables administrative access. Restart the server after changing the setting.

```text
/cityManager help
/cityManager list [cityId]
/cityManager setLevel <buildingId> <level> [cityId]
/cityManager destroy <buildingId> [cityId]
```

The optional city ID is the world ID; it defaults to the caller's current world. Only unlocked worlds with the city feature are eligible. Building IDs are `guild-hall`, `forge`, `workshop` and `mage-tower` in the sample catalog. Levels are positive and must exist in the catalog; use destroy rather than level zero. Administration bypasses costs and level prerequisites, but other buildings require a Hall to exist. Remove other buildings before deleting the Hall; the command never silently deletes other buildings. Upgrades and downgrades keep the parcel. Destroy releases the parcel. Errors do not mutate saved state.

Commands persist state on the authoritative server. Terrain overlays and live chunk invalidation must consume the saved state before changes are visible in exploration.
