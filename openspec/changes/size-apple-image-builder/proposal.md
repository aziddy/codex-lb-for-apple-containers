## Why

`up` and `build` call `container build` without `--cpus` or `--memory`, so Apple's BuildKit builder VM runs with its defaults of 2 CPUs and 2 GB. On `container` 1.3.0, `container build` also deletes a running builder of a different size, cache included, and recreates it at the requested size. As a result, resizing the builder with `container builder start` does not last past the next `up`.

On 2026-12-14 the first `up` after upstream moved the image to Python 3.15 and Rust 1.100 could not reuse any cached layer. On 2 CPUs it built for more than 17 minutes without finishing. In an earlier attempt, uv stalled for 196 seconds and then failed on its 30-second read timeout, while apt in the same step fetched at 58 MB/s. Run from a 12-CPU, 16 GB builder, the same uncached build took about one minute; the uv step took 14 seconds and the Rust egress worker 23 seconds. The whole `up`, including a volume repair and 13 migrations, took 1 minute 40 seconds.

## What Changes

- Every `container build` the lifecycle command runs, from both `up` and `build`, passes `--cpus` and `--memory` sized from the host: half of `hw.ncpu`, and a quarter of `hw.memsize` in whole GiB capped at 16 GiB, never below Apple's 2 CPU / 2 GiB default.
- When the host values cannot be read, the command passes the 2 CPU / 2 GiB floor explicitly, so the build still runs.
- The command reports the builder size it requested before building.
- Because each build passes the same size, the builder and its cache survive between builds. The first build after this change recreates a default-size builder once.
- Add fake-runtime regressions for the computed size on a typical, small, and large host, for the unreadable-host fallback, and for `up` and `build` passing the same arguments.
- Update the Apple Containers guide and the capability context to describe the automatic sizing in place of the earlier note that resizing does not last.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `deployment-installation`: Apple Containers image builds size the BuildKit builder from the host instead of using Apple's default.

## Impact

- Affected areas: `scripts/apple-container.sh`, `tests/unit/test_apple_container_lifecycle.py`, `docs/deployment/apple-containers.md`, and the deployment-installation OpenSpec spec and context.
- The builder VM takes more host CPU and memory while it runs. On the 18-core, 48 GB development Mac it is 9 CPUs and 12 GiB.
- No new `CODEX_LB_*` setting, environment variable, README section, CLI subcommand, migration, image change, or public API change. The sizing is zero-config, in line with PRINCIPLES.md P1 and P2.
