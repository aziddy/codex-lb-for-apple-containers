## ADDED Requirements

### Requirement: Apple Containers sets an explicit memory limit for codex-lb

The Apple Containers up operation MUST create the managed `codex-lb` container with an explicit `--memory 1280M` instead of relying on the Apple runtime's default, and MUST NOT add a setting for it. The operator guide MUST state the limit, that restart keeps the limit the container was created with, and how to recognize an out-of-memory kill.

#### Scenario: Up creates the container with the explicit limit

- **WHEN** the operator runs the Apple Containers up command
- **THEN** the managed container is created with `--memory 1280M`

#### Scenario: Restart keeps the created limit

- **GIVEN** a managed container created with an earlier memory limit
- **WHEN** the operator runs the Apple Containers restart command
- **THEN** the existing container is started without being recreated
- **AND** its memory limit does not change until the next up
