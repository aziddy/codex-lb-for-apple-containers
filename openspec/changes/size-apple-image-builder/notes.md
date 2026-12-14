# Validation notes

## Local checks (2026-12-14)

- `tests/unit/test_apple_container_lifecycle.py`: 60 passed (53 existing + 7 new). Against the previous script (`git show HEAD:scripts/apple-container.sh`), the new sizing tests and the updated build-failure assertion fail (8 failed), so they cover the change.
- `sh -n scripts/apple-container.sh`: ok.
- `ruff check` / `ruff format --check` on the test file: clean.
- `git diff --check`: clean.
- `openspec validate size-apple-image-builder --strict`: valid. `openspec validate --specs`: 67 passed. With `--strict`, `deployment-installation` still reports long-text warnings, but only on the older Apple requirements (indexes 3-5), not on this one.

## Apple silicon host (18 cores, 48 GB, `container` 1.3.0)

- `size_builder` computes `--cpus 9 --memory 12G` for this Mac.
- A throwaway `FROM scratch` build passing those arguments (`codex-lb-builder-probe:tmp`, deleted afterwards) recreated the builder from 12 CPUs / 16384 MB to 9 CPUs / 12288 MB. This confirms both that `container build` accepts the arguments and that it replaces a builder of a different size. The live `codex-lb` container, its volume and the `codex-lb:apple-local` tag were not touched; `/health/ready` stayed 200.
- Earlier the same day, a builder started by hand with `container builder start --cpus 12 --memory 16G` was replaced by a 2-CPU builder as soon as the unmodified script ran `container build`. That observation motivated this change.
- Timing evidence for the sizing decision is in the capability `context.md` (17+ minutes unfinished on 2 CPUs versus about one minute uncached on 12 CPUs).
