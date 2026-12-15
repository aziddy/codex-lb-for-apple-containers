## Why

`up` creates `codex-lb` without `--memory`, so it runs on Apple's 1 GiB default. On 2026-12-14 the container was using 829 MiB shortly after startup, and later that day the guest kernel OOM-killed the main process within a second of it preparing a 60.7 MB `response.create`. The service stayed down until it was restarted by hand.

## What Changes

- `up` passes `--memory 1280M` when it creates the managed container.
- The Apple Containers guide explains the limit, how to recognize an out-of-memory kill, and that `restart` keeps the limit the container was created with.

1280 MiB is the size the operator chose. It adds 256 MiB of headroom but is not proven to survive a request of that size; 2 GiB or more was recommended, since Responses ingress accepts bodies up to 128 MiB.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `deployment-installation`: the Apple Containers launcher sets an explicit memory limit for `codex-lb`.

## Impact

- Affected areas: `scripts/apple-container.sh`, `tests/unit/test_apple_container_lifecycle.py`, `docs/deployment/apple-containers.md`, and the deployment-installation OpenSpec spec and context.
- Existing containers keep their limit until the next `up`.
- No new setting, environment variable, CLI subcommand, migration, or API change.
