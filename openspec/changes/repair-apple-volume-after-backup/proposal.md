## Why

`check-apple-volume-filesystem` made `up` and `restart` run `e2fsck -p -f` before every start and fail closed when preen mode refused a fix. On 2026-09-22 and again on 2026-10-22 an unclean macOS shutdown left the same damage: a `store.db-shm` directory entry pointing at a deleted inode, plus an unattached inode holding an orphaned SQLite write-ahead-log file. Preen cleared the entry and then stopped on "Unattached inode", which e2fsck never repairs unattended. Both times codex-lb stayed down until the operator backed up the volume image by hand and ran the documented `e2fsck -f -y` recipe, which then repaired the volume with no data loss. That recipe is mechanical, and the step that makes it safe (an APFS clone of the image) is instant, so the lifecycle command should run it instead of handing it to the operator.

## What Changes

- When the preen pass reports errors it did not correct, `up` and `restart` take an APFS clone of the `codex-lb-data` volume image into the user's home directory, run `e2fsck -f -y`, then verify the result read-only with `e2fsck -f -n`, and continue only when verification reports a clean filesystem.
- The backup is clone-only: the command confirms that the image and the home directory share one APFS filesystem before copying, because `cp -c` silently falls back to a full copy of the 512 GB sparse image otherwise. When no clone can be made, the command does not run `e2fsck -y` and fails closed with the existing manual recipe.
- When the full repair or its verification does not yield a clean filesystem, the command fails closed as today, leaves an existing container stopped, and names the preserved backup.
- The command reports the backup path and the `lost+found` follow-up after a full repair and never deletes backups.
- Add fake-runtime regressions for the backup-repair-verify order, each backup precondition, repair and verification failures on `up` and `restart`, and the clean and preen paths staying backup-free.
- Update the Apple Containers guide, capability context, and spec to describe the automatic full repair and when the manual recipe still applies.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `deployment-installation`: the Apple Containers volume-check requirement now repairs preen-refused errors after a verified clone backup instead of always failing closed.

## Impact

- Affected areas: `scripts/apple-container.sh`, `tests/unit/test_apple_container_lifecycle.py`, `docs/deployment/apple-containers.md`, and the deployment-installation OpenSpec spec and context.
- No image change: the production image already ships `e2fsprogs`.
- A full repair adds two short-lived check containers (repair and verify) to that start, a few seconds each. Clean and preen-repaired starts are unchanged.
- Each full repair leaves one clone named `~/codex-lb-data-volume.img.bak-<timestamp>`. It costs almost no space at first and grows toward the volume's allocated size as the live volume changes; the operator deletes it after checking the dashboard.
- No new `CODEX_LB_*` setting, README section, CLI subcommand, migration, or public API change.
