## Context

The preen-only check (`check-apple-volume-filesystem`) deliberately listed "automatic backups ... or running `e2fsck -y` without the operator" as a non-goal, on the assumption that preen-refused damage would be rare and varied. Two incidents since then (2026-09-22, 2026-10-22) showed the opposite: the recurring shutdown signature always ends with an unattached inode, which preen refuses by design, and both times the manual `-y` recipe recovered the volume completely. In both, the inodes reconnected into `lost+found` were 4-8 KB SQLite write-ahead-log files (magic `0x377f0682`). On 2026-10-22 the one orphaned frame (page 56) was byte-identical to the same page of the database, so it had already been checkpointed, and `PRAGMA integrity_check` on the repaired `store.db` returned `ok`.

## Goals / Non-Goals

**Goals:**

- Recover the recurring unclean-shutdown damage during `up` and `restart` with no operator action.
- Make every automatic `e2fsck -y` reversible by cloning the volume image first, and never run it without that clone.
- Start codex-lb only on a filesystem that a read-only check reports clean.
- Keep the existing split between "known inconsistent" (leave stopped) and "could not verify" (up may restart the previous container).

**Non-Goals:**

- Pruning old backups. Deleting a backup is the operator's decision.
- Checking SQLite integrity from the script. The application already runs its own startup checks against `store.db`.
- Repairing a volume the runtime cannot mount (`errno 117`); that remains the documented host-side path.
- Preventing the damage at host shutdown.

## Decisions

### Back up, repair with `-y`, verify with `-n`

After preen returns status 4, the host clones the image, then runs the existing guest program twice more with a different e2fsck mode: `-y` to repair, then `-n` to verify read-only. The guest program now takes the mode as its second argument, so all three passes share one code path and the offset-by-100 status contract. The `-y` result is accepted only within 100..103, and verification must return exactly 100. `-y` alone can exit 1 ("corrected") while e2fsck still recommends another pass, so the separate read-only pass is the only result the start decision trusts.

### Backup only before the destructive pass

Preen applies fixes e2fsck considers safe without a human, so the clone is taken after preen and before `-y`. Cloning before every check would leave a backup per start. The backup therefore records the post-preen state, which is also what the manual recipe captured in both incidents.

### Clone-only, proved before copying

`cp -c` uses `clonefile(2)` but, per its manual, falls back to `copyfile(2)` when the target filesystem cannot clone. For a 512 GB sparse image on a filesystem without holes, that fallback writes the full apparent size and can fill the disk. The command therefore requires `stat -f %Sd` to name the same device for the image and `$HOME`, and `diskutil info` to report that device as `apfs`, before calling `cp -c`. It locates the image from `container volume inspect` rather than hard-coding Apple's application-support path, so a relocated app root is handled or fails closed. It also refuses an existing backup path. Any failed precondition means no `-y` pass and the existing manual recipe.

### Backups live in the home directory

`~/codex-lb-data-volume.img.bak-<YYYYMMDD-HHMMSS>` matches the name the guide already used for the manual backup and sits next to the operator's own files, where it is visible and easy to delete. Writing beside `volume.img` inside Apple's volume directory would guarantee the same filesystem but would put an unmanaged file into a directory the runtime owns and deletes with the volume.

### Every post-preen failure is "known inconsistent"

Once preen has reported uncorrected errors, nothing later can make the volume trustworthy except a clean verification. A failed clone, a CLI failure during `-y`, or a failed verification all return the uncorrected status (4), so `up` leaves the previous container stopped instead of restarting it on a damaged filesystem.

## Risks / Trade-offs

- [`e2fsck -y` can delete or truncate data it cannot place] → the pre-repair clone preserves the post-preen image, and the command prints its path and the `lost+found` follow-up.
- [Backups accumulate and grow as the live volume diverges] → one per full repair, bounded by the volume's allocated size (about 1 GB today); documented, never deleted automatically.
- [A non-APFS home directory or a relocated app root] → the precondition check fails closed with the manual recipe instead of copying.
- [Two extra short-lived containers on the repair path] → seconds, and only after an unclean shutdown.

## Migration Plan

No data or image migration. The change takes effect on the next `up` or `restart` from an updated checkout. Existing manual backups are untouched.
