## MODIFIED Requirements

### Requirement: Apple Containers start operations verify the data volume filesystem

After any existing managed container has been stopped and before the up or restart operation initializes, creates, or starts codex-lb, the lifecycle command MUST run a non-interactive ext4 check (`e2fsck -p -f`) against the block device backing `codex-lb-data` from a short-lived root container that unmounts the volume first. The check MUST use the production image, which MUST ship `e2fsprogs`, and the Linux capability granted to the check container MUST NOT be granted to the application container.

When the check reports errors it did not correct, the lifecycle command MUST create a backup of the volume image reported by `container volume inspect` as an APFS clone in the user's home directory before any further repair. It MUST confirm that the image and the home directory share one APFS filesystem before copying, MUST NOT fall back to a full copy, and MUST NOT overwrite an existing file. After the backup exists, it MUST run `e2fsck -f -y` from the same kind of short-lived container and then a read-only `e2fsck -f -n` verification, and it MUST NOT run `e2fsck -f -y` without that backup. It MUST report the backup path after a full repair and MUST NOT delete backups.

The operation MUST continue only when the check reports a clean filesystem or automatically corrected errors, or when a full repair is followed by a verification that reports a clean filesystem, and MUST report which outcome occurred. When the backup cannot be created, the full repair or verification does not produce a clean result, or either fails to run, the operation MUST NOT initialize, delete, create, or start codex-lb, MUST leave an existing managed container stopped, and MUST exit non-zero with manual-repair guidance that names any backup it created. When the first check cannot run or does not produce an e2fsck result, the operation MUST NOT start codex-lb and MUST exit non-zero with the observed status; the up operation MAY restart a managed container it stopped. The check and repair MUST NOT delete, reset, or prune the volume.

#### Scenario: Clean volume is verified before every start

- **GIVEN** a managed codex-lb container whose `codex-lb-data` filesystem is consistent
- **WHEN** the operator runs up or restart
- **THEN** the managed container is stopped before the filesystem check runs
- **AND** up runs the check after the image build and before the ownership initializer and the replacement launch
- **AND** restart runs the check before starting the existing container
- **AND** no backup or full repair runs
- **AND** the command reports that the filesystem is clean and codex-lb becomes ready

#### Scenario: Recoverable errors after an unclean host shutdown are repaired

- **GIVEN** the Mac was shut down or the Apple container services were killed while codex-lb was running
- **AND** the `codex-lb-data` filesystem holds inconsistencies that `e2fsck -p` can correct, such as a directory entry that references a deleted inode
- **WHEN** the operator runs up or restart
- **THEN** the check repairs the filesystem without operator input and without a backup
- **AND** the command reports that errors were repaired
- **AND** codex-lb starts and becomes ready

#### Scenario: Errors preen refuses are repaired after a clone backup

- **GIVEN** the `codex-lb-data` filesystem holds errors that `e2fsck -p` refuses to correct, such as an unattached inode
- **AND** the volume image and the user's home directory are on the same APFS filesystem
- **WHEN** the operator runs up or restart
- **THEN** the command clones the volume image into the home directory before running `e2fsck -f -y`
- **AND** it verifies the result with `e2fsck -f -n` before continuing
- **AND** it reports the backup path and that errors were repaired
- **AND** codex-lb starts and becomes ready

#### Scenario: No clone backup means no full repair

- **GIVEN** the `codex-lb-data` filesystem holds errors that `e2fsck -p` refuses to correct
- **AND** the volume image cannot be located, is on a different filesystem from the home directory or on one that is not APFS, or cannot be cloned
- **WHEN** the operator runs up or restart
- **THEN** `e2fsck -f -y` does not run
- **AND** the operation exits non-zero with guidance that names the volume and the manual backup and `e2fsck` repair commands
- **AND** an existing managed container is neither deleted nor restarted
- **AND** no ownership initializer or replacement launch runs

#### Scenario: Full repair that does not verify fails closed

- **GIVEN** a running managed codex-lb container
- **AND** the `codex-lb-data` filesystem holds errors that `e2fsck -p` refuses to correct
- **AND** the clone backup succeeds
- **AND** `e2fsck -f -y` fails to run, or leaves errors, or the `e2fsck -f -n` verification does not report a clean filesystem
- **WHEN** the operator runs up or restart
- **THEN** the operation exits non-zero and names the preserved backup
- **AND** the managed container is neither deleted nor restarted
- **AND** no ownership initializer or replacement launch runs

#### Scenario: Check cannot run

- **GIVEN** a running managed codex-lb container
- **AND** the check container cannot start, or the image lacks `e2fsck`, or the check exits without an e2fsck result
- **WHEN** the operator runs up
- **THEN** the operation exits non-zero with the observed status and rebuild guidance
- **AND** the previously running container is restarted rather than deleted
- **AND** when the operator runs restart instead, the container is left stopped with the same guidance

#### Scenario: Operator guidance explains unclean shutdown recovery

- **WHEN** an operator reads the Apple Containers guide
- **THEN** it states that Apple's container services stop at logout or shutdown without shutting the guest down
- **AND** it recommends stopping codex-lb before shutting down the Mac
- **AND** it explains that starting codex-lb outside the lifecycle command skips the check
- **AND** it explains the automatic clone backup, where backups are written, and that they are never deleted automatically
- **AND** it provides the manual repair recipe for when the automatic repair cannot run or does not verify
