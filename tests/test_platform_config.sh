#!/usr/bin/env bash
# Exercise platform recovery against private YAML fixtures, never RR partitions.
set -euo pipefail
command -v yq >/dev/null || { echo "Mike Farah yq v4 is required" >&2; exit 1; }
rr="$(cd "$(dirname "$0")/../files/initrd/opt/rr" && pwd)"
. "${rr}/include/configFile.sh"
. "${rr}/include/platformConfig.sh"
root="$(mktemp -d)"
trap 'rm -rf "${root}"' EXIT
WORK_PATH="${rr}"
PART1_PATH="${root}/p1"
USER_CONFIG_FILE="${PART1_PATH}/user-config.yml"
mkdir "${PART1_PATH}" "${root}/platforms"

cat >"${root}/base" <<'YAML'
platform: epyc7002
model: SA6400
modelid: SA6400
productver: "7.2"
buildnum: "69057"
smallnum: "8"
kernel: custom
lkm: prod
sn: private-test-canary
mac1: 001122334455
addons: {example: ''}
modules: {example: ''}
synoinfo: {maxlanport: '8'}
extension:
  values: [one, 2, false]
YAML

fail() { echo "FAIL: $*" >&2; exit 1; }
reset_fixture() {
  WORK_PATH="${rr}"
  cp "${root}/base" "${USER_CONFIG_FILE}"
  rm -f "${PART1_PATH}/.build" "${root}/diagnostics"
}
check_value() {
  [ "$(readConfigKey "$1" "${USER_CONFIG_FILE}")" = "$2" ] || fail "unexpected $1"
}
check_cleanup() {
  [ -z "$(find "${PART1_PATH}" -name '*.platform.*' -print)" ] || fail "left a staged configuration"
}
check_unrelated() {
  yq eval 'del(.dt, .kver, .kpre)' "${USER_CONFIG_FILE}" >"${root}/unrelated-after"
  yq eval 'del(.dt, .kver, .kpre)' "${root}/before" >"${root}/unrelated-before"
  cmp -s "${root}/unrelated-before" "${root}/unrelated-after" || fail "changed unrelated configuration"
}
check_idempotent() {
  cp "${USER_CONFIG_FILE}" "${root}/unchanged"
  rm -f "${PART1_PATH}/.build"
  ensurePlatformConfig || fail "rejected a complete configuration"
  cmp -s "${USER_CONFIG_FILE}" "${root}/unchanged" || fail "rewrote a complete configuration"
  [ ! -e "${PART1_PATH}/.build" ] || fail "requested an unnecessary rebuild"
}
check_rejected() {
  cp "${USER_CONFIG_FILE}" "${root}/before"
  if ensurePlatformConfig >"${root}/diagnostics" 2>&1; then fail "accepted unsupported platform configuration"; fi
  cmp -s "${USER_CONFIG_FILE}" "${root}/before" || fail "modified rejected configuration"
  [ ! -e "${PART1_PATH}/.build" ] || fail "marked rejected configuration for rebuild"
  [ -s "${root}/diagnostics" ] || fail "missing failure diagnostic"
  if grep -q private-test-canary "${root}/diagnostics"; then fail "printed private configuration"; fi
  check_cleanup
}

# The real SA6400 failure: legacy fields can be absent, null or empty strings.
# Use the repository's platform catalogue, including its merged YAML aliases.
for representation in missing empty null; do
  reset_fixture
  case "${representation}" in
    empty) printf 'dt: ""\nkver: ""\nkpre: ""\n' >>"${USER_CONFIG_FILE}" ;;
    null) printf 'dt: null\nkver: null\nkpre: null\n' >>"${USER_CONFIG_FILE}" ;;
  esac
  cp "${USER_CONFIG_FILE}" "${root}/before"
  ensurePlatformConfig || fail "failed to restore ${representation} SA6400 fields"
  check_value dt true
  check_value kver 5.10.55
  check_value kpre 7.2
  [ -e "${PART1_PATH}/.build" ] || fail "recovery did not invalidate old build"
  check_unrelated
  check_idempotent
done

# An isolated missing field must be repaired too, especially kpre when kver
# remains present (the old concatenated-kernel sanity check did not catch it).
for key in dt kver kpre; do
  reset_fixture
  printf 'dt: "true"\nkver: "5.10.55"\nkpre: "7.2"\n' >>"${USER_CONFIG_FILE}"
  deleteConfigKey "${key}" "${USER_CONFIG_FILE}"
  cp "${USER_CONFIG_FILE}" "${root}/before"
  ensurePlatformConfig || fail "failed to restore missing ${key}"
  check_value dt true
  check_value kver 5.10.55
  check_value kpre 7.2
  [ -e "${PART1_PATH}/.build" ] || fail "missing ${key} did not request rebuild"
  check_unrelated
done

# false is a valid DT value, not an empty value (including YAML boolean false).
reset_fixture
writeConfigKey platform apollolake "${USER_CONFIG_FILE}"
writeConfigKey model DS918+ "${USER_CONFIG_FILE}"
cp "${USER_CONFIG_FILE}" "${root}/before"
ensurePlatformConfig || fail "failed non-DT platform recovery"
check_value dt false
check_value kver 4.4.302
check_value kpre 7.2
check_unrelated
check_idempotent
yq eval '.dt = false' --inplace "${USER_CONFIG_FILE}"
check_idempotent

# Do not replace explicitly selected nonempty fields while filling another.
reset_fixture
printf 'dt: false\nkver: "custom-version"\nkpre: "custom-prefix"\n' >>"${USER_CONFIG_FILE}"
check_idempotent
deleteConfigKey dt "${USER_CONFIG_FILE}"
ensurePlatformConfig || fail "failed partial custom configuration recovery"
check_value dt true
check_value kver custom-version
check_value kpre custom-prefix

# Unknown selections must never receive partial values from another platform.
for selection in platform productver; do
  reset_fixture
  writeConfigKey "${selection}" unsupported "${USER_CONFIG_FILE}"
  check_rejected
  printf 'dt: true\nkver: "custom-version"\nkpre: "custom-prefix"\n' >>"${USER_CONFIG_FILE}"
  check_rejected
done
for selection in platform productver; do
  reset_fixture
  deleteConfigKey "${selection}" "${USER_CONFIG_FILE}"
  check_rejected
done

# Platforms may legitimately have no kernel prefix. Recover the other fields
# and accept the result repeatedly without rewriting an empty prefix.
for prefix in 'kpre: ""' 'kpre: null' '# no kpre'; do
  reset_fixture
  WORK_PATH="${root}/platforms"
  cat >"${WORK_PATH}/platforms.yml" <<YAML
platforms:
  epyc7002:
    dt: true
    productvers:
      "7.2":
        kver: "5.10.55"
        ${prefix}
YAML
  ensurePlatformConfig || fail "rejected legitimate empty prefix"
  check_value dt true
  check_value kver 5.10.55
  check_value kpre ''
  [ -e "${PART1_PATH}/.build" ] || fail "did not rebuild after prefixless recovery"
  check_idempotent
done

# Validate the entire catalogue entry before writing even the first field.
for invalid in 'dt: ""' 'dt: null' 'dt: invalid' 'kver: ""' 'kver: null'; do
  reset_fixture
  WORK_PATH="${root}/platforms"
  cat >"${WORK_PATH}/platforms.yml" <<'YAML'
platforms:
  epyc7002:
    dt: true
    productvers:
      "7.2": {kver: "5.10.55", kpre: "7.2"}
YAML
  case "${invalid}" in
    dt:*) expression=".platforms.epyc7002.dt = ${invalid#dt: }" ;;
    kver:*) expression=".platforms.epyc7002.productvers.\"7.2\".kver = ${invalid#kver: }" ;;
  esac
  # Quote the intentionally invalid string for the yq expression.
  expression="${expression/%= invalid/= \"invalid\"}"
  yq eval "${expression}" --inplace "${WORK_PATH}/platforms.yml"
  check_rejected
done

# A failed write must stop the caller, not report successful recovery. The
# rebuild marker may remain to ensure an interrupted repair gets retried.
reset_fixture
cp "${USER_CONFIG_FILE}" "${root}/before"
(
  writeConfigKey() { return 1; }
  if ensurePlatformConfig >"${root}/diagnostics" 2>&1; then fail "ignored configuration write failure"; fi
)
cmp -s "${USER_CONFIG_FILE}" "${root}/before" || fail "changed configuration after failed write"
if grep -q private-test-canary "${root}/diagnostics"; then fail "printed configuration after write failure"; fi
check_cleanup

# A catalogue that cannot be read or parsed is not an empty set of defaults.
for source in missing malformed; do
  reset_fixture
  WORK_PATH="${root}/platforms"
  rm -f "${WORK_PATH}/platforms.yml"
  if [ "${source}" = malformed ]; then printf 'platforms: [\n' >"${WORK_PATH}/platforms.yml"; fi
  check_rejected
done
reset_fixture
printf 'invalid: [\n' >>"${USER_CONFIG_FILE}"
check_rejected

# Staging, marking and publication failures leave the original file intact.
# A failed final rename may leave .build, but must not leave the stage behind.
for operation in mktemp cp touch mv; do
  reset_fixture
  cp "${USER_CONFIG_FILE}" "${root}/before"
  (
    case "${operation}" in
      mktemp) mktemp() { return 1; } ;;
      cp) cp() { return 1; } ;;
      touch) touch() { return 1; } ;;
      mv) mv() { return 1; } ;;
    esac
    if ensurePlatformConfig >"${root}/diagnostics" 2>&1; then fail "ignored ${operation} failure"; fi
  )
  cmp -s "${USER_CONFIG_FILE}" "${root}/before" || fail "changed configuration after ${operation} failure"
  if [ "${operation}" = mv ]; then
    [ -e "${PART1_PATH}/.build" ] || fail "lost rebuild marker after publication failure"
  else
    [ ! -e "${PART1_PATH}/.build" ] || fail "marked rebuild before ${operation} failure"
  fi
  check_cleanup
done

# Exercise both real patch entry points. CHROOT_PATH redirects every RR path to
# private fixtures. No .timezone is supplied (i18n.sh can update /etc/localtime
# when it exists), and the original DSM files are deliberately absent so neither
# script can reach deletion, extraction, patching, device access or boot code.
CHROOT_PATH="${root}/entry"
WORK_PATH="${rr}"
PART1_PATH="${CHROOT_PATH}/mnt/p1"
USER_CONFIG_FILE="${PART1_PATH}/user-config.yml"
mkdir -p "${PART1_PATH}" "${CHROOT_PATH}/mnt/p2" "${CHROOT_PATH}/mnt/p3" "${CHROOT_PATH}/tmp"
for script in ramdisk-patch zimage-patch; do
  cp "${root}/base" "${USER_CONFIG_FILE}"
  cp "${USER_CONFIG_FILE}" "${root}/before"
  rm -f "${PART1_PATH}/.build"
  if CHROOT_PATH="${CHROOT_PATH}" WORK_PATH="${WORK_PATH}" bash "${rr}/${script}.sh" >"${root}/entry-output" 2>&1; then
    fail "${script} ignored absent original DSM image"
  fi
  case "${script}" in ramdisk-patch) original=rd.gz ;; zimage-patch) original=zImage ;; esac
  grep -Fxq "ERROR: ${CHROOT_PATH}/mnt/p2/${original} not found!" "${CHROOT_PATH}/tmp/log.txt" || fail "${script} did not reach original-image check"
  check_value dt true
  check_value kver 5.10.55
  check_value kpre 7.2
  check_unrelated
  [ -e "${PART1_PATH}/.build" ] || fail "${script} recovery did not mark a rebuild"
  check_cleanup
done

echo "Platform configuration recovery checks passed"
