#!/usr/bin/env bash
# Download the firmware for a commit (default: HEAD) and walk both halves
# through flashing, one at a time.
#
#   ./scripts/flash.sh              # build of HEAD
#   ./scripts/flash.sh <sha>        # build of a specific commit
#
# Waits FLASH_TIMEOUT seconds (default 60) for each half's bootloader volume to
# appear, so the clock restarts for the right half rather than running out while
# you swap cables. Override the firmware directory with ZMK_FIRMWARE_DIR.
set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
dest="${ZMK_FIRMWARE_DIR:-$repo_root/firmware}"
timeout_s="${FLASH_TIMEOUT:-60}"

# A UF2 bootloader volume always carries this marker, whatever it's named.
bootloader_volume() {
  local v
  for v in /Volumes/*; do
    if [ -f "$v/INFO_UF2.TXT" ]; then
      echo "$v"
      return 0
    fi
  done
  return 1
}

wait_for_mount() {
  local deadline=$((SECONDS + timeout_s)) vol
  while [ "$SECONDS" -lt "$deadline" ]; do
    if vol="$(bootloader_volume)"; then
      echo "$vol"
      return 0
    fi
    sleep 1
  done
  return 1
}

# The board reboots as soon as it has a complete file, taking the volume with
# it. That disappearance is the only trustworthy success signal.
wait_for_eject() {
  local vol="$1" deadline=$((SECONDS + 30))
  while [ "$SECONDS" -lt "$deadline" ]; do
    [ -d "$vol" ] || return 0
    sleep 1
  done
  return 1
}

flash_half() {
  local side="$1" file vol
  file="$(find "$dest" -maxdepth 1 -name "*${side}*.uf2" | head -n1 || true)"
  if [ -z "$file" ]; then
    echo "No .uf2 for the $side half in $dest" >&2
    return 1
  fi

  # Don't prompt for the next half until the previous one has let go of /Volumes.
  if bootloader_volume >/dev/null; then
    echo
    echo "Waiting for the previous bootloader volume to eject ..."
    wait_for_eject "$(bootloader_volume)" || true
  fi

  echo
  echo "==> FLASH $side — double-tap reset on the $side half (${timeout_s}s)"
  if ! vol="$(wait_for_mount)"; then
    echo "    Timed out waiting for the $side bootloader to mount." >&2
    return 1
  fi

  echo "    $vol mounted — writing $(basename "$file")"
  # -X skips extended attributes; without it cp fails on the trailing xattr
  # copy once the board has already rebooted out from under it.
  cp -X "$file" "$vol/" 2>/dev/null || true

  if wait_for_eject "$vol"; then
    echo "    $side flashed."
  else
    echo "    $vol never ejected — the flash probably did not take." >&2
    return 1
  fi
}

"$repo_root/scripts/fetch-firmware.sh" "$@"

for side in left right; do
  flash_half "$side"
done

echo
echo "Both halves flashed."
