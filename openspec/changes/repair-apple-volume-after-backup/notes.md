## Verification evidence

### Automated gates

- `sh -n scripts/apple-container.sh`: passes. `shellcheck` is not installed on the host.
- `.venv/bin/python -m pytest tests/unit/test_apple_container_lifecycle.py -q`: 53 passed. New or rewritten cases cover backup-repair-verify ordering on `up` and `restart`, five backup preconditions (inspect failure, missing image, device mismatch, non-APFS filesystem, clone failure), an existing backup path, five repair/verify failure combinations on replace `up` (including CLI failures during `-y` and `-n`), fresh `up`, and `restart`, plus clean and preen-repaired starts staying backup-free.
- Against the pre-change script, the new backup and repair cases fail as expected (31 failed, 22 passed; the older cases fail too because the fake runtime now requires the e2fsck mode argument).
- `.venv/bin/ruff check` and `ruff format --check` on the test file: clean.
- `git diff --check`: clean.
- `openspec validate --specs`: not run; the checkout still has no `openspec` executable.

### Apple runtime smoke (Apple silicon, macOS 27, `container` CLI 1.3, 2026-10-22)

The live `codex-lb` container, the `codex-lb-data` volume, and the `codex-lb:apple-local` tag were not touched. A copy of the script with `VOLUME_NAME=codex-lb-fsck-smoke`, the backup directory pointed at a scratch folder, and the command dispatch replaced by a bare `check_volume` call exercised the real check path:

- Setup: `container volume create -s 1G codex-lb-fsck-smoke`; wrote an 8 KB random `/victim` (sha256 `912ea6fe...f450`), unmounted, `debugfs -w -R "unlink /victim"`. `e2fsck -f -n` reported `Unattached inode 12`, exit 4, the incident's signature.
- Repair path: preen printed `UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY` / `Unattached inode 12`; the script cloned the image (`backed up ... to .../codex-lb-fsck-smoke-volume.img.bak-20261022-200313`), `e2fsck -y` connected inode 12 to `/lost+found` and fixed its ref count, the `-n` verification passed, and `check_volume` returned 0 after about 2.3 s. `lost+found/#12` had the original sha256, so the orphaned data survived intact. The backup differed from the repaired image, so it holds the pre-repair state.
- Idempotence: a second run reported `filesystem is clean` and created no backup.
- Clone guard: after reproducing a second unattached inode, the backup directory was pointed at a mounted 20 MB HFS+ disk image (`disk4s1`). The script warned that the image `is not on the same filesystem`, printed the manual recipe, ran no `-y` pass, wrote nothing to the HFS+ volume, and returned 4.
- Cleanup: detached the disk image and ran `container volume delete codex-lb-fsck-smoke`; only `codex-lb-data` remains, and the live `codex-lb` kept its start time and kept answering `/health/ready` with `database: ok`.

The `up` and `restart` wiring around `check_volume` is unchanged from `check-apple-volume-filesystem` and is covered here by the fake-runtime tests. A full `restart` against a disposable managed container was not run, because it would have to publish the same localhost ports as the live instance.

## Verification report

| Dimension | Result |
|---|---|
| Completeness | All tasks except strict OpenSpec validation are done; that gate is blocked by the missing executable. |
| Correctness | Unit tests pin ordering, every backup precondition, and every post-preen failure staying "known inconsistent"; the real runtime confirmed repair of the incident signature, data preservation in `lost+found`, and the clone-only guard. |
| Coherence | Delta requirement text is identical to the main spec block; the guide and context describe only behavior the script implements. |

Keep this change active until the repository has an approved `openspec` executable and strict validation passes.
