#!/usr/bin/env bash
#
# This is free software, licensed under the MIT License. See /LICENSE.
#

###############################################################################
# Restore derived fields missing from an older/incomplete loader configuration.
# Do not reconfigure the model/version: that would reset user-selected options.
function ensurePlatformConfig() (
  local PLATFORM PRODUCTVER DEFAULTS DT KVER KPRE KEY VALUE STAGE=""
  local -A MISSING=()
  PLATFORM="$(readConfigKey "platform" "${USER_CONFIG_FILE}")"
  PRODUCTVER="$(readConfigKey "productver" "${USER_CONFIG_FILE}")"

  # Expand the catalogue's YAML merges before selecting the DSM version. Treat
  # the selected names as data, and validate all defaults before changing files.
  DEFAULTS="$(RR_PLATFORM="${PLATFORM}" RR_PRODUCTVER="${PRODUCTVER}" yq eval -e '
    .platforms[strenv(RR_PLATFORM)] | explode(.) as $platform |
    $platform.productvers[strenv(RR_PRODUCTVER)] as $version |
    select(($platform.dt == true or $platform.dt == false) and
      ($version.kver | tag == "!!str") and ($version.kver != "") and
      ($version.kpre == null or ($version.kpre | tag == "!!str"))) |
    [$platform.dt, $version.kver, ($version.kpre // "")] | select(length == 3) | @tsv
  ' "${WORK_PATH}/platforms.yml" 2>/dev/null)" || {
    echo "ERROR: Platform defaults for the selected platform and productversion not found or invalid." >&2
    exit 1
  }
  IFS=$'\t' read -r DT KVER KPRE <<<"${DEFAULTS}"
  for KEY in dt kver kpre; do
    case "${KEY}" in dt) VALUE="${DT}" ;; kver) VALUE="${KVER}" ;; kpre) VALUE="${KPRE}" ;; esac
    # false is a valid DT value; an empty catalogue prefix is also valid.
    if [ -n "${VALUE}" ] && [ -z "$(readConfigKey "${KEY}" "${USER_CONFIG_FILE}")" ]; then
      MISSING["${KEY}"]="${VALUE}"
    fi
  done
  [ ${#MISSING[@]} -eq 0 ] && exit 0

  # Publish all recovered fields together. Keep a rebuild marker even if the
  # final rename fails, so a retry cannot boot artifacts made with missing DT.
  STAGE="$(mktemp "${USER_CONFIG_FILE}.platform.XXXXXX")" || {
    echo "ERROR: Cannot stage platform configuration." >&2
    exit 1
  }
  trap 'rm -f "${STAGE}"' EXIT
  trap 'exit 1' HUP INT TERM
  cp -p "${USER_CONFIG_FILE}" "${STAGE}" || exit 1
  for KEY in dt kver kpre; do
    if [ -n "${MISSING[${KEY}]:-}" ]; then
      writeConfigKey "${KEY}" "${MISSING[${KEY}]}" "${STAGE}" || {
        echo "ERROR: Cannot restore platform configuration." >&2
        exit 1
      }
    fi
  done
  touch "${PART1_PATH}/.build" && mv -f "${STAGE}" "${USER_CONFIG_FILE}" || {
    echo "ERROR: Cannot save platform configuration or mark it for rebuild." >&2
    exit 1
  }
)
