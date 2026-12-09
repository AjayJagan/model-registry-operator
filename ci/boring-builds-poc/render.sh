#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
images_file=${1:?Supply the Snapshot-derived image JSON file}
digest_pattern='^[a-z0-9.:-]+/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$'

if [[ $# -gt 1 ]]; then
    overlay=$2
    mkdir "$overlay"
else
    overlay=$(mktemp -d)
    trap 'rm -rf "$overlay"' EXIT
fi
cp -R "${3:-.}/config/overlays/aihub/." "$overlay/"

cat ci/boring-builds-poc/support-images.env > "$overlay/params.env"
jq -er --arg pattern "$digest_pattern" '
  if keys != ["async-upload", "operator", "registry"] or
      any(.[]; type != "string" or (test($pattern) | not)) then
    error("Expected three digest-pinned images from the PoC Snapshot")
  else
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_OPERATOR_IMAGE=\(.operator)",
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_IMAGE=\(.registry)",
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_JOB_ASYNC_UPLOAD_IMAGE=\(.["async-upload"])"
  end
' "$images_file" >> "$overlay/params.env"

printf '%s\n' 'RELATED_IMAGE_RHAI_AI_HUB_CATALOG_IMAGE=' \
    'CATALOG_DATA_IMAGE_STREAM_SOURCE=' 'BENCHMARK_DATA_IMAGE_STREAM_SOURCE=' >> "$overlay/params.env"

if [[ $# -eq 1 ]]; then
    oc kustomize "$overlay"
fi
