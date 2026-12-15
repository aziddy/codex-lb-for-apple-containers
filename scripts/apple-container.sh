#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "${SCRIPT_DIR}/.." && pwd)

CONTAINER_CLI=container
CONTAINER_NAME=codex-lb
IMAGE_NAME=codex-lb:apple-local
VOLUME_NAME=codex-lb-data
CONTAINER_DATA_DIR=/var/lib/codex-lb
CONTAINER_NETWORK=default
MANAGED_LABEL_KEY=io.codex-lb.managed-by
MANAGED_LABEL_VALUE=apple-container-script
ENV_FILE=${ROOT_DIR}/.env.local
READY_URL=http://127.0.0.1:2455/health/ready
READY_ATTEMPTS=90
STOP_TIMEOUT_SECONDS=40
# Apple's 1 GiB container default was OOM-killed by one 60 MB Responses request.
CONTAINER_MEMORY=1280M
# Apple's default BuildKit builder size; also the floor for the host-derived size.
BUILDER_MIN_CPUS=2
BUILDER_MIN_MEMORY_GIB=2
BUILDER_MAX_MEMORY_GIB=16
# Runs inside the guest as: sh -c "${VOLUME_CHECK_PROGRAM}" sh <mount point> <e2fsck mode>.
# The guest reports e2fsck's status offset by 100 so the host cannot confuse a
# CLI or VM failure (often exit 1) with e2fsck's "errors corrected" (also 1).
VOLUME_CHECK_PROGRAM='dev=$(findmnt -n -o SOURCE "$1") || exit 64; umount "$1" || exit 65; e2fsck "$2" -f "$dev"; exit $((100 + $?))'

say() {
  printf '[apple-container] %s\n' "$*"
}

warn() {
  printf '[apple-container] warning: %s\n' "$*" >&2
}

fail() {
  printf '[apple-container] error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage: scripts/apple-container.sh [command]

Commands:
  up       Build the checked-out source, recreate codex-lb, and wait for readiness (default)
  build    Build the checked-out source without changing the running container
  restart  Check codex-lb-data, then restart the managed container without rebuilding it
  down     Stop and delete the managed container while preserving codex-lb-data
  status   Inspect the managed container
  logs     Follow the managed container logs
  help     Show this help
EOF
}

preflight() {
  command -v "${CONTAINER_CLI}" >/dev/null 2>&1 \
    || fail "Apple's container CLI was not found. Install version 1.3 or newer from https://github.com/apple/container/releases."

  [ "$(uname -s)" = Darwin ] \
    || fail "Apple Containers support requires macOS 26 or newer on Apple silicon."
  [ "$(uname -m)" = arm64 ] \
    || fail "Apple Containers support requires an Apple silicon Mac (arm64)."

  macos_version=$(sw_vers -productVersion 2>/dev/null || true)
  macos_major=${macos_version%%.*}
  case ${macos_major} in
    ''|*[!0-9]*)
      fail "Could not determine the macOS version."
      ;;
  esac
  [ "${macos_major}" -ge 26 ] \
    || fail "Apple Containers support requires macOS 26 or newer; found ${macos_version}."

  cli_version_output=$("${CONTAINER_CLI}" --version 2>&1) \
    || fail "Could not execute ${CONTAINER_CLI} --version."
  cli_version=$(printf '%s\n' "${cli_version_output}" | sed -n 's/^container CLI version \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  [ -n "${cli_version}" ] \
    || fail "Could not parse the container CLI version from: ${cli_version_output}"

  cli_major=${cli_version%%.*}
  cli_minor=${cli_version#*.}
  if [ "${cli_major}" -lt 1 ] || { [ "${cli_major}" -eq 1 ] && [ "${cli_minor}" -lt 3 ]; }; then
    fail "container CLI 1.3 or newer is required; found ${cli_version_output}."
  fi
}

system_is_running() {
  "${CONTAINER_CLI}" system status >/dev/null 2>&1
}

ensure_system() {
  if system_is_running; then
    return
  fi

  say "starting Apple container services"
  "${CONTAINER_CLI}" system start --enable-kernel-install
  system_is_running || fail "Apple container services did not become ready. Run 'container system status' for details."
}

require_running_system() {
  system_is_running \
    || fail "Apple container services are not running. Run 'container system start' first."
}

require_curl() {
  command -v curl >/dev/null 2>&1 \
    || fail "curl is required to verify ${READY_URL}."
}

is_ipv4_address() {
  ipv4_value=${1:-}
  case ${ipv4_value} in
    ''|.*|*.|*..*|*[!0-9.]*)
      return 1
      ;;
  esac

  ipv4_old_ifs=${IFS}
  IFS=.
  set -- ${ipv4_value}
  IFS=${ipv4_old_ifs}
  [ "$#" -eq 4 ] || return 1

  for ipv4_octet do
    case ${ipv4_octet} in
      0)
        ;;
      0*)
        return 1
        ;;
    esac
    [ "${ipv4_octet}" -le 255 ] 2>/dev/null || return 1
  done
}

network_ipv4_gateway() {
  network_inspection=$("${CONTAINER_CLI}" network inspect "${CONTAINER_NETWORK}") \
    || fail "could not inspect Apple's '${CONTAINER_NETWORK}' network. Run 'container network inspect ${CONTAINER_NETWORK}' and 'container system logs' for details."

  network_gateway_candidates=$(printf '%s\n' "${network_inspection}" \
    | tr ',' '\n' \
    | sed -n 's/.*"ipv4Gateway"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  network_gateway_count=$(printf '%s\n' "${network_gateway_candidates}" \
    | sed '/^$/d' \
    | wc -l \
    | tr -d '[:space:]')

  [ "${network_gateway_count}" = 1 ] \
    || fail "Apple's '${CONTAINER_NETWORK}' network must report exactly one IPv4 gateway. Inspect it with 'container network inspect ${CONTAINER_NETWORK}'."

  network_gateway=$(printf '%s\n' "${network_gateway_candidates}" | sed -n '1p')
  is_ipv4_address "${network_gateway}" \
    || fail "Apple's '${CONTAINER_NETWORK}' network reported an invalid IPv4 gateway: ${network_gateway}"

  printf '%s\n' "${network_gateway}"
}

container_exists() {
  "${CONTAINER_CLI}" list --all --quiet | grep -Fqx "${CONTAINER_NAME}"
}

container_is_running() {
  "${CONTAINER_CLI}" list --quiet | grep -Fqx "${CONTAINER_NAME}"
}

container_is_managed() {
  "${CONTAINER_CLI}" inspect "${CONTAINER_NAME}" 2>/dev/null \
    | grep -Eq '"io\.codex-lb\.managed-by"[[:space:]]*:[[:space:]]*"apple-container-script"'
}

require_managed_if_present() {
  if container_exists && ! container_is_managed; then
    fail "a container named '${CONTAINER_NAME}' already exists but is not managed by this script; rename or remove it explicitly."
  fi
}

require_managed_container() {
  container_exists \
    || fail "the managed '${CONTAINER_NAME}' container does not exist; run 'scripts/apple-container.sh up' first."
  container_is_managed \
    || fail "the '${CONTAINER_NAME}' container is not managed by this script and was left untouched."
}

# Sets builder_cpus and builder_memory_gib from the host. `container build`
# replaces a running builder whose size differs from its --cpus/--memory, which
# default to 2 CPUs and 2 GB, so the same explicit size on every build keeps
# the builder and its cache while giving compile-heavy layers more CPUs.
size_builder() {
  host_cpus=$(sysctl -n hw.ncpu 2>/dev/null) || host_cpus=
  host_memory_bytes=$(sysctl -n hw.memsize 2>/dev/null) || host_memory_bytes=
  case ${host_cpus} in
    ''|*[!0-9]*) host_cpus=0 ;;
  esac
  case ${host_memory_bytes} in
    ''|*[!0-9]*) host_memory_bytes=0 ;;
  esac

  builder_cpus=$((host_cpus / 2))
  [ "${builder_cpus}" -ge "${BUILDER_MIN_CPUS}" ] || builder_cpus=${BUILDER_MIN_CPUS}

  builder_memory_gib=$((host_memory_bytes / 1073741824 / 4))
  [ "${builder_memory_gib}" -le "${BUILDER_MAX_MEMORY_GIB}" ] || builder_memory_gib=${BUILDER_MAX_MEMORY_GIB}
  [ "${builder_memory_gib}" -ge "${BUILDER_MIN_MEMORY_GIB}" ] || builder_memory_gib=${BUILDER_MIN_MEMORY_GIB}
}

build_image() {
  size_builder
  say "building ${IMAGE_NAME} from ${ROOT_DIR} with a ${builder_cpus}-CPU, ${builder_memory_gib} GiB builder"
  "${CONTAINER_CLI}" build \
    --cpus "${builder_cpus}" \
    --memory "${builder_memory_gib}G" \
    --platform linux/arm64 \
    --tag "${IMAGE_NAME}" \
    "${ROOT_DIR}"
}

stop_managed_container() {
  if container_is_running; then
    say "stopping ${CONTAINER_NAME}"
    "${CONTAINER_CLI}" stop --time "${STOP_TIMEOUT_SECONDS}" "${CONTAINER_NAME}"
  fi
}

initialize_volume() {
  say "initializing ${VOLUME_NAME} ownership"
  "${CONTAINER_CLI}" run \
    --rm \
    --user 0 \
    --entrypoint chown \
    --volume "${VOLUME_NAME}:${CONTAINER_DATA_DIR}" \
    "${IMAGE_NAME}" \
    app:app \
    "${CONTAINER_DATA_DIR}"
}

print_volume_repair_guidance() {
  cat >&2 <<EOF
[apple-container] ${VOLUME_NAME} was not repaired automatically because its image could not be backed up first.
[apple-container] Back up the volume image reported by '${CONTAINER_CLI} volume inspect ${VOLUME_NAME}' first,
[apple-container] then repair it while ${CONTAINER_NAME} is stopped:
[apple-container]   ${CONTAINER_CLI} run --rm --user 0 --cap-add CAP_SYS_ADMIN --entrypoint sh --volume ${VOLUME_NAME}:/mnt ${IMAGE_NAME} \\
[apple-container]     -c 'dev=\$(findmnt -n -o SOURCE /mnt) && umount /mnt && e2fsck -f -y "\$dev"'
[apple-container] See docs/deployment/apple-containers.md, "The data volume fails its filesystem check".
EOF
}

# Exit status: the guest's 100 + e2fsck status for the given e2fsck mode
# (-p preen, -y repair, -n read-only), or the CLI's own failure status.
run_volume_fsck() {
  "${CONTAINER_CLI}" run \
    --rm \
    --user 0 \
    --cap-add CAP_SYS_ADMIN \
    --entrypoint sh \
    --volume "${VOLUME_NAME}:${CONTAINER_DATA_DIR}" \
    "${IMAGE_NAME}" \
    -c "${VOLUME_CHECK_PROGRAM}" \
    sh \
    "${CONTAINER_DATA_DIR}" \
    "$1"
}

# Prints the backup path. cp -c silently falls back to a full copy when it
# cannot clone, which would write the sparse image's whole apparent size
# (512 GB by default), so the image and $HOME must share one APFS device first.
backup_volume_image() {
  volume_inspection=$("${CONTAINER_CLI}" volume inspect "${VOLUME_NAME}") || {
    warn "could not inspect ${VOLUME_NAME} to locate its image."
    return 1
  }
  volume_image=$(printf '%s\n' "${volume_inspection}" \
    | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    | sed 's#\\/#/#g')
  if [ -z "${volume_image}" ] || [ ! -f "${volume_image}" ]; then
    warn "could not locate the ${VOLUME_NAME} image file from '${CONTAINER_CLI} volume inspect ${VOLUME_NAME}'."
    return 1
  fi

  volume_device=$(stat -f %Sd "${volume_image}") || volume_device=
  backup_device=$(stat -f %Sd "${HOME}") || backup_device=
  if [ -z "${volume_device}" ] || [ "${volume_device}" != "${backup_device}" ]; then
    warn "${volume_image} is not on the same filesystem as ${HOME}, so it cannot be cloned there."
    return 1
  fi
  if ! diskutil info "${volume_device}" | grep -Eq '^[[:space:]]*Type \(Bundle\):[[:space:]]*apfs[[:space:]]*$'; then
    warn "${volume_image} is not on an APFS filesystem, so it cannot be cloned."
    return 1
  fi

  volume_backup="${HOME}/${VOLUME_NAME}-volume.img.bak-$(date +%Y%m%d-%H%M%S)"
  if [ -e "${volume_backup}" ]; then
    warn "${volume_backup} already exists and was left untouched."
    return 1
  fi
  cp -c "${volume_image}" "${volume_backup}" || {
    warn "could not clone ${volume_image} to ${volume_backup}."
    return 1
  }
  printf '%s\n' "${volume_backup}"
}

warn_volume_not_repaired() {
  warn "$1; the pre-repair image is preserved at ${volume_backup}. See docs/deployment/apple-containers.md, \"The data volume fails its filesystem check\"."
}

# Runs only after preen left errors uncorrected, so every failure here leaves a
# volume known to be inconsistent and the caller must not start codex-lb on it.
repair_volume() {
  say "${VOLUME_NAME} has errors that e2fsck -p does not repair unattended; backing up its image before a full repair"
  volume_backup=$(backup_volume_image) || {
    print_volume_repair_guidance
    return 1
  }
  say "backed up ${VOLUME_NAME} to ${volume_backup}"

  say "repairing ${VOLUME_NAME} with e2fsck -y"
  volume_repair_exit=0
  run_volume_fsck -y || volume_repair_exit=$?
  case ${volume_repair_exit} in
    100|101|102|103)
      ;;
    *)
      warn_volume_not_repaired "e2fsck -y did not repair ${VOLUME_NAME} (repair exited ${volume_repair_exit})"
      return 1
      ;;
  esac

  say "verifying the repaired ${VOLUME_NAME} filesystem"
  volume_verify_exit=0
  run_volume_fsck -n || volume_verify_exit=$?
  if [ "${volume_verify_exit}" -ne 100 ]; then
    warn_volume_not_repaired "${VOLUME_NAME} did not verify clean after e2fsck -y (verification exited ${volume_verify_exit})"
    return 1
  fi

  say "${VOLUME_NAME} filesystem errors were repaired; the pre-repair image is preserved at ${volume_backup}"
  say "e2fsck may have moved orphaned files into lost+found; delete the backup once the dashboard looks right"
}

# Exit status: 0 when the volume is clean or was repaired, 4 when it is known
# to hold errors that were not repaired, 1 when the check could not run or
# produce an e2fsck result.
check_volume() {
  say "checking ${VOLUME_NAME} filesystem"
  volume_check_exit=0
  run_volume_fsck -p || volume_check_exit=$?

  case ${volume_check_exit} in
    100)
      say "${VOLUME_NAME} filesystem is clean"
      ;;
    101|102|103)
      say "${VOLUME_NAME} filesystem errors were repaired"
      ;;
    104|105|106|107)
      repair_volume || return 4
      ;;
    227)
      warn "e2fsck is missing from ${IMAGE_NAME}; run 'scripts/apple-container.sh up' to rebuild the image."
      return 1
      ;;
    *)
      warn "could not verify the ${VOLUME_NAME} filesystem (check exited ${volume_check_exit}); run '${CONTAINER_CLI} system logs' for details. If the runtime could not mount the volume, see docs/deployment/apple-containers.md, \"The data volume fails its filesystem check\"."
      return 1
      ;;
  esac
}

print_recent_logs() {
  printf '[apple-container] recent container logs:\n' >&2
  "${CONTAINER_CLI}" logs -n 100 "${CONTAINER_NAME}" >&2 || true
}

wait_for_ready() {
  say "waiting for ${READY_URL}"
  attempt=1
  while [ "${attempt}" -le "${READY_ATTEMPTS}" ]; do
    if curl --fail --silent --show-error --max-time 2 "${READY_URL}" >/dev/null 2>&1; then
      say "ready: http://localhost:2455"
      return
    fi

    if ! container_is_running; then
      print_recent_logs
      fail "${CONTAINER_NAME} exited before it became ready."
    fi

    sleep 1
    attempt=$((attempt + 1))
  done

  print_recent_logs
  fail "${CONTAINER_NAME} did not become ready within ${READY_ATTEMPTS} seconds."
}

run_container() {
  network_gateway=$1
  set -- run \
    --detach \
    --name "${CONTAINER_NAME}" \
    --label "${MANAGED_LABEL_KEY}=${MANAGED_LABEL_VALUE}" \
    --network "${CONTAINER_NETWORK}" \
    --memory "${CONTAINER_MEMORY}" \
    --publish 127.0.0.1:2455:2455 \
    --publish 127.0.0.1:1455:1455 \
    --volume "${VOLUME_NAME}:${CONTAINER_DATA_DIR}"

  if [ -f "${ENV_FILE}" ]; then
    say "loading ${ENV_FILE}"
    set -- "$@" --env-file "${ENV_FILE}"
  fi

  # Apple container VMs do not expose Docker's /.dockerenv marker, and host
  # loopback publication enters through the VM gateway. Keep both lifecycle
  # overrides after the optional env file so the supported path stays exact.
  set -- "$@" --env "CODEX_LB_DATA_DIR=${CONTAINER_DATA_DIR}"
  set -- "$@" --env "CODEX_LB_PROXY_UNAUTHENTICATED_CLIENT_CIDRS=${network_gateway}/32"
  set -- "$@" "${IMAGE_NAME}"
  say "starting ${CONTAINER_NAME}"
  "${CONTAINER_CLI}" "$@"
}

up() {
  preflight
  require_curl
  ensure_system
  require_managed_if_present
  network_gateway=$(network_ipv4_gateway)
  say "using ${CONTAINER_NETWORK} network gateway ${network_gateway}/32 for protected localhost proxy access"

  # Keep the current deployment running if the fallible image build fails.
  build_image

  # Close the ownership-check race before any existing container is mutated.
  require_managed_if_present

  if container_exists; then
    was_running=false
    if container_is_running; then
      was_running=true
    fi
    stop_managed_container

    volume_check_status=0
    check_volume || volume_check_status=$?
    if [ "${volume_check_status}" -ne 0 ]; then
      # Uncorrected errors must not be written to again; any other check failure
      # says nothing about the volume, so keep the previous process serving.
      if [ "${was_running}" = true ] && [ "${volume_check_status}" -ne 4 ]; then
        say "volume check did not complete; restarting the previous ${CONTAINER_NAME}"
        "${CONTAINER_CLI}" start "${CONTAINER_NAME}" || true
      fi
      fail "${VOLUME_NAME} was not verified; the previous ${CONTAINER_NAME} was not deleted."
    fi

    if ! initialize_volume; then
      if [ "${was_running}" = true ]; then
        say "volume initialization failed; restarting the previous ${CONTAINER_NAME}"
        "${CONTAINER_CLI}" start "${CONTAINER_NAME}" || true
      fi
      fail "could not make ${VOLUME_NAME} writable by the image's non-root app user; the previous container was not deleted."
    fi

    "${CONTAINER_CLI}" delete "${CONTAINER_NAME}"
  else
    check_volume || fail "${VOLUME_NAME} was not verified; ${CONTAINER_NAME} was not created."
    initialize_volume || fail "could not make ${VOLUME_NAME} writable by the image's non-root app user."
  fi

  run_container "${network_gateway}"
  wait_for_ready
}

build() {
  preflight
  ensure_system
  build_image
}

restart() {
  preflight
  require_curl
  ensure_system
  require_managed_container
  stop_managed_container
  check_volume || fail "${VOLUME_NAME} was not verified; ${CONTAINER_NAME} was left stopped."
  say "starting ${CONTAINER_NAME}"
  "${CONTAINER_CLI}" start "${CONTAINER_NAME}"
  wait_for_ready
}

down() {
  preflight
  ensure_system
  require_managed_if_present

  if ! container_exists; then
    say "${CONTAINER_NAME} is already down; ${VOLUME_NAME} was left untouched"
    return
  fi

  stop_managed_container
  "${CONTAINER_CLI}" delete "${CONTAINER_NAME}"
  say "removed ${CONTAINER_NAME}; ${VOLUME_NAME} was preserved"
}

status() {
  preflight
  require_running_system
  require_managed_container
  "${CONTAINER_CLI}" inspect "${CONTAINER_NAME}"
}

logs() {
  preflight
  require_running_system
  require_managed_container
  "${CONTAINER_CLI}" logs --follow "${CONTAINER_NAME}"
}

command=${1:-up}
case ${command} in
  up)
    up
    ;;
  build)
    build
    ;;
  restart)
    restart
    ;;
  down)
    down
    ;;
  status)
    status
    ;;
  logs)
    logs
    ;;
  help|-h|--help)
    usage
    ;;
  *)
    usage >&2
    fail "unknown command: ${command}"
    ;;
esac
