#!/usr/bin/env bash
# Wait for the GitHub Actions build of a commit (default: HEAD) and download the
# resulting .uf2 files into a local, gitignored directory.
#
#   ./scripts/fetch-firmware.sh                   # the keyboard halves, build of HEAD
#   ./scripts/fetch-firmware.sh <sha>             # ... build of a specific commit
#   ./scripts/fetch-firmware.sh --all             # every .uf2, incl. settings_reset
#   ./scripts/fetch-firmware.sh --target left     # only names matching a substring
#
# settings_reset is skipped by default; it only matters when clearing bluetooth
# pairings, and it rebuilds identically every time. --target may be repeated.
# Override the destination with ZMK_FIRMWARE_DIR.
set -euo pipefail

sha=""
all=0
targets=()

while [ $# -gt 0 ]; do
  case "$1" in
    --all)      all=1; shift ;;
    --target)   [ $# -ge 2 ] || { echo "--target needs a value" >&2; exit 2; }
                targets+=("$2"); shift 2 ;;
    --target=*) targets+=("${1#*=}"); shift ;;
    -h|--help)  sed -n '2,12p' "$0" | cut -c3-; exit 0 ;;
    -*)         echo "Unknown option: $1" >&2; exit 2 ;;
    *)          sha="$1"; shift ;;
  esac
done

repo_root="$(git rev-parse --show-toplevel)"
dest="${ZMK_FIRMWARE_DIR:-$repo_root/firmware}"
sha="${sha:-$(git rev-parse HEAD)}"
short="${sha:0:7}"

# Decide whether a given .uf2 filename should be kept.
keep() {
  [ "$all" -eq 1 ] && return 0
  if [ "${#targets[@]}" -gt 0 ]; then
    local t
    for t in "${targets[@]}"; do
      case "$1" in *"$t"*) return 0 ;; esac
    done
    return 1
  fi
  case "$1" in *settings_reset*) return 1 ;; *) return 0 ;; esac
}

# The run doesn't exist the instant a push lands, so poll for it for ~2.5 min.
run_id=""
echo "Looking for a workflow run for $short ..."
for _ in $(seq 1 30); do
  run_id="$(gh run list --workflow build.yml --limit 20 \
    --json databaseId,headSha \
    --jq "[.[] | select(.headSha == \"$sha\")] | .[0].databaseId // empty")"
  [ -n "$run_id" ] && break
  sleep 5
done

if [ -z "$run_id" ]; then
  echo "No workflow run found for $short — has it been pushed?" >&2
  exit 1
fi

echo "Watching run $run_id ..."
gh run watch "$run_id" --exit-status

# Unpack somewhere disposable so a partial fetch can't leave half a set behind.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
gh run download "$run_id" --dir "$tmp"

mkdir -p "$dest"
# Clear every previous .uf2, including ones this run won't replace, so nothing
# stale is left sitting there looking current.
find "$dest" -maxdepth 1 -name '*.uf2' -delete

kept=0
skipped=()
while IFS= read -r f; do
  base="$(basename "$f")"
  if keep "$base"; then
    mv -f "$f" "$dest/"
    kept=$((kept + 1))
  else
    skipped+=("$base")
  fi
done < <(find "$tmp" -name '*.uf2')

if [ "$kept" -eq 0 ]; then
  echo "Build produced no .uf2 matching the requested targets." >&2
  exit 1
fi

echo
echo "Firmware for $short in $dest:"
ls -1 "$dest"
if [ "${#skipped[@]}" -gt 0 ]; then
  echo
  echo "Skipped (--all to include): ${skipped[*]}"
fi
