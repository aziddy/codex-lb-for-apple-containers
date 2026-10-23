## 1. Lifecycle script

- [x] 1.1 Pass the e2fsck mode to the guest check program as its second argument and route the preen, repair, and verify passes through one helper; verify `sh -n` passes and the guest program still has no host-side expansion.
- [x] 1.2 Add a clone-only backup step that locates the image from `container volume inspect`, requires the image and `$HOME` to share one APFS device, refuses an existing path, and runs `cp -c`; verify each precondition through the fake-runtime tests.
- [x] 1.3 On preen status 4, back up, run `e2fsck -f -y`, then require `e2fsck -f -n` to report clean before continuing; return the uncorrected status for every failure after preen so `up` never restarts the previous container on a damaged volume; verify through the fake-runtime tests.

## 2. Regression coverage

- [x] 2.1 Teach the fake `container` CLI the mode-specific check exits, `volume inspect`, and fake `stat`, `diskutil`, `cp`, and `date` with a test-owned `$HOME`; verify existing tests still pass with the defaults.
- [x] 2.2 Add tests for backup-repair-verify ordering and the reported backup on `up` and `restart`, each backup precondition failure, repair and verification failures, and clean and preen-repaired starts staying backup-free; verify the focused pytest file passes.

## 3. Specifications and operator documentation

- [x] 3.1 Add the MODIFIED delta requirement and scenarios, then sync them into `openspec/specs/deployment-installation/spec.md`; verify the main spec text matches the delta.
- [x] 3.2 Update the capability `context.md` with the incident evidence, the backup-then-repair decision, the clone-only guard, and the failure modes; keep it free of normative duplication.
- [x] 3.3 Update `docs/deployment/apple-containers.md`: quick-start step, safety-net paragraph, and the filesystem-check troubleshooting section, including backup location, `lost+found`, and when the manual recipe still applies.

## 4. Validation

- [x] 4.1 Run the focused unit tests, ruff check/format, `sh -n`, and `git diff --check`; record results in `notes.md`.
- [x] 4.2 On the Apple silicon host, without touching the live `codex-lb` container, its volume, or its image tag, reproduce an unattached inode on a disposable volume and verify the script's check path clones, repairs, and verifies it; remove only the disposable resources.
- [ ] 4.3 Run strict OpenSpec validation; the repository still has no approved `openspec` executable, so keep this change active until that gate passes.
