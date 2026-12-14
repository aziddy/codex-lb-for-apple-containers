## 1. Lifecycle script

- [x] 1.1 Add a helper that reads `hw.ncpu` and `hw.memsize` with `sysctl -n`, derives half the CPUs and a quarter of the memory in whole GiB capped at 16 GiB with a 2 CPU / 2 GiB floor, and falls back to the floor for any value that is not a positive integer; verify `sh -n` passes.
- [x] 1.2 Pass the computed `--cpus` and `--memory` to `container build` in `build_image`, which both `up` and `build` use, and report the requested size before building; verify through the fake-runtime tests.

## 2. Regression coverage

- [x] 2.1 Add a fake `sysctl` to the fake runtime with test-controlled `hw.ncpu`, `hw.memsize`, and failure modes, and update existing exact build-command assertions; verify the existing tests still pass.
- [x] 2.2 Add tests for the typical, small, and large hosts, the unreadable-host fallback, the reported size, and `up` and `build` passing identical sizes; verify the focused pytest file passes.

## 3. Specifications and operator documentation

- [x] 3.1 Sync the ADDED requirement into `openspec/specs/deployment-installation/spec.md`; verify the main spec text matches the delta.
- [x] 3.2 Update the capability `context.md` with the measured slow build, the builder-recreation behavior, and the sizing decision; keep it free of normative duplication.
- [x] 3.3 Update the "Image builds are slow" section of `docs/deployment/apple-containers.md` to describe the automatic sizing and how to check it.

## 4. Validation

- [x] 4.1 Run the focused unit tests, ruff check/format, `sh -n`, `git diff --check`, and strict OpenSpec validation; record results in `notes.md`.
- [x] 4.2 On the Apple silicon host, without touching the live `codex-lb` container or its volume, confirm the computed size for this Mac and that `container build` accepts the arguments; record the result in `notes.md`.
