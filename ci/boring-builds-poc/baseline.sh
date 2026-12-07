#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
repo_root="$PWD"
utilities_revision=e3dbeec54938674a76917acbaf4d28bb2f4467ff
utilities=$(mktemp -d)
trap 'rm -rf "$utilities"' EXIT

# The pinned nested testing module uses a local replacement for its sibling
# framework module, so build the adapter with both modules from that revision.
git -C "$utilities" init -q
git -C "$utilities" fetch -q --depth=1 https://github.com/opendatahub-io/odh-platform-utilities.git "$utilities_revision"
git -C "$utilities" checkout -q --detach "$utilities_revision"
cd "$utilities/framework/testing"
cp "$repo_root/ci/boring-builds-poc/baseline.go" aihub-poc-baseline.go
GOWORK=off go run -mod=readonly -tags=aihub_poc_baseline aihub-poc-baseline.go "$repo_root/release-nudge.yaml"
