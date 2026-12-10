#!/usr/bin/env bash
# Rewrite a WoW 1.12 Config.wtf toward a Raspberry Pi 5 60 fps preset.
# Only the seven frame keys below are touched, and only when already present.
set -euo pipefail

usage() {
  printf 'Usage: %s [--dry-run] CONFIG\n' "$(basename "$0")" >&2
}

dry=0
if [[ "${1:-}" == "--dry-run" ]]; then
  dry=1
  shift
fi

if [[ $# -ne 1 || -z "${1:-}" ]]; then
  usage
  exit 1
fi

config="$1"
if [[ ! -f "$config" ]]; then
  printf 'Not a file: %s\n' "$config" >&2
  exit 1
fi

# Settled Pi 5 60 fps values. Absent keys are left absent.
preset_value() {
  case "$1" in
    gxResolution) printf '%s' '1280x720' ;;
    gxRefresh) printf '%s' '60' ;;
    gxMultisample) printf '%s' '0' ;;
    gxVSync) printf '%s' '0' ;;
    farclip) printf '%s' '177' ;;
    spellEffectLevel) printf '%s' '0' ;;
    particleDensity) printf '%s' '1.0' ;;
    *) return 1 ;;
  esac
}

tmp="$(mktemp)"
cleanup() { rm -f "$tmp"; }
trap cleanup EXIT

while IFS= read -r line || [[ -n "$line" ]]; do
  if [[ "$line" =~ ^SET[[:space:]]+([A-Za-z0-9_]+)[[:space:]]+\"(.*)\"[[:space:]]*$ ]]; then
    key="${BASH_REMATCH[1]}"
    if value="$(preset_value "$key")"; then
      if [[ "$dry" -eq 1 ]]; then
        printf '%s %s\n' "$key" "$value"
      fi
      printf 'SET %s "%s"\n' "$key" "$value" >>"$tmp"
      continue
    fi
  fi
  printf '%s\n' "$line" >>"$tmp"
done <"$config"

if [[ "$dry" -eq 0 ]]; then
  cat "$tmp" >"$config"
fi
