#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cli=${IAC_CLI:-terraform}
command -v "$cli" >/dev/null

# Test worker placement groups against the whole module, every provider mocked.
# LOCK_FILE, when set, pins the providers to a lock file's versions and hashes.
cp "$root"/*.tf "$root/supported_versions.json" "$work/"
cp "$root/tests/placement_groups/"*.tftest.hcl "$work/"
cp "$root/tests/placement_groups/location.tf.tmpl" "$work/location.tf"
if [[ -n "${LOCK_FILE:-}" ]]; then
  cp "$LOCK_FILE" "$work/.terraform.lock.hcl"
fi
"$cli" -chdir="$work" init -backend=false -input=false -no-color
"$cli" -chdir="$work" test -no-color "$@"
