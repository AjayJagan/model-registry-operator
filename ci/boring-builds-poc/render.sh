#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
operator_image=${1:?Supply the candidate operator image pullspec}
digest_pattern='^[a-z0-9.:-]+/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$'
if [[ ! $operator_image =~ $digest_pattern ]]; then
    echo "The operator image must be pinned by digest" >&2
    exit 1
fi

overlay=$(mktemp -d)
trap 'rm -rf "$overlay"' EXIT
cp -R config/overlays/aihub/. "$overlay/"

jq -er --arg pattern "$digest_pattern" '
  [
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_JOB_ASYNC_UPLOAD_IMAGE",
    "RELATED_IMAGE_POSTGRESQL_16_IMAGE",
    "RELATED_IMAGE_ODH_KUBE_RBAC_PROXY_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_METADATA_COLLECTION_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_PERFORMANCE_DATA_IMAGE"
  ] as $expected
  | if keys == ($expected | sort) and all(.[]; type == "string" and test($pattern))
    then to_entries[] | "\(.key)=\(.value)"
    else error("release-nudge.yaml must contain the six expected digest-pinned images")
    end
' release-nudge.yaml > "$overlay/params.env"

{
    printf 'RELATED_IMAGE_ODH_MODEL_REGISTRY_OPERATOR_IMAGE=%s\n' "$operator_image"
    printf '%s\n' 'RELATED_IMAGE_RHAI_AI_HUB_CATALOG_IMAGE=' \
        'CATALOG_DATA_IMAGE_STREAM_SOURCE=' 'BENCHMARK_DATA_IMAGE_STREAM_SOURCE='
} >> "$overlay/params.env"

oc kustomize "$overlay"
