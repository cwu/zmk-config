#!/usr/bin/env bash
# Wait for the GitHub Actions build of a commit (default: HEAD) and download the
# resulting .uf2 files into a local, gitignored directory.
#
#   ./scripts/fetch-firmware.sh            # build of HEAD
#   ./scripts/fetch-firmware.sh <sha>      # build of a specific commit
#
# Override the destination with ZMK_FIRMWARE_DIR.
set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
dest="${ZMK_FIRMWARE_DIR:-$repo_root/firmware}"
sha="${1:-$(git rev-parse HEAD)}"
short="${sha:0:7}"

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

rm -rf "$dest"
mkdir -p "$dest"
gh run download "$run_id" --dir "$dest"

# Artifacts unpack into per-artifact subdirectories; flatten them out.
find "$dest" -mindepth 2 -name '*.uf2' -exec mv -f {} "$dest"/ \;
find "$dest" -mindepth 1 -type d -empty -delete

echo
echo "Firmware for $short in $dest:"
ls -1 "$dest"
