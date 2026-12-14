## ADDED Requirements

### Requirement: Apple Containers image builds size the builder from the host

Every image build the Apple Containers lifecycle command runs, from up or build, MUST pass explicit `--cpus` and `--memory` to `container build`: half of the host's `hw.ncpu` and a quarter of its `hw.memsize` in whole GiB, rounded down, with memory capped at 16 GiB and neither below Apple's default of 2 CPUs and 2 GiB. A host value that cannot be read MUST fall back to that floor. The command MUST report the requested size before building and MUST NOT add a setting for it.

#### Scenario: Typical host gets a larger builder

- **GIVEN** a host that reports 18 CPUs and 48 GiB of memory
- **WHEN** the operator runs up or build
- **THEN** `container build` receives `--cpus 9 --memory 12G`
- **AND** the command reports a 9-CPU, 12 GiB builder before building

#### Scenario: Small host keeps Apple's default floor

- **GIVEN** a host that reports 2 CPUs and 4 GiB of memory
- **WHEN** the operator runs up
- **THEN** `container build` receives `--cpus 2 --memory 2G`

#### Scenario: Large host memory is capped

- **GIVEN** a host that reports 32 CPUs and 256 GiB of memory
- **WHEN** the operator runs up
- **THEN** `container build` receives `--cpus 16 --memory 16G`

#### Scenario: Unreadable host values fall back to the floor

- **GIVEN** `sysctl` cannot report the host's CPU count or memory size
- **WHEN** the operator runs up
- **THEN** `container build` receives `--cpus 2 --memory 2G`
- **AND** the build and the rest of the up operation proceed as usual

#### Scenario: Repeated builds keep one builder size

- **GIVEN** a host whose CPU count and memory size do not change
- **WHEN** the operator runs up and later runs up or build again
- **THEN** every `container build` receives the same `--cpus` and `--memory` values
