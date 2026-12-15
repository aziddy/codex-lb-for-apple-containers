## 1. Implementation

- [x] 1.1 Pass an explicit `--memory 1280M` in `run_container`; verify `sh -n` passes.
- [x] 1.2 Assert the limit in the fresh `up` lifecycle test; verify it fails against the previous script.

## 2. Specifications and documentation

- [x] 2.1 Sync the requirement and context to `openspec/specs/deployment-installation/`.
- [x] 2.2 Document the limit and out-of-memory diagnosis in `docs/deployment/apple-containers.md`.

## 3. Validation

- [x] 3.1 Run the focused unit tests, ruff, `sh -n`, `git diff --check`, and strict OpenSpec validation.
- [x] 3.2 Confirm the live container runs at 1280 MiB and reports ready.
