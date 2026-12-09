#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
operator_image=${1:?Supply the candidate operator image pullspec}
nudge_file=${NUDGE_FILE:-release-nudge.yaml}
require_poc_repositories=${REQUIRE_POC_REPOSITORIES:-true}
digest_pattern='^[a-z0-9.:-]+/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$'
if [[ ! $operator_image =~ $digest_pattern ]]; then
    echo "The operator image must be pinned by digest" >&2
    exit 1
fi

overlay=$(mktemp -d)
trap 'rm -rf "$overlay"' EXIT
cp -R config/overlays/aihub/. "$overlay/"

jq -er --arg pattern "$digest_pattern" --arg require_poc_repositories "$require_poc_repositories" '
  [
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_REGISTRY_JOB_ASYNC_UPLOAD_IMAGE",
    "RELATED_IMAGE_POSTGRESQL_16_IMAGE",
    "RELATED_IMAGE_ODH_KUBE_RBAC_PROXY_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_METADATA_COLLECTION_IMAGE",
    "RELATED_IMAGE_ODH_MODEL_PERFORMANCE_DATA_IMAGE"
  ] as $expected
  | if keys != ($expected | sort) then
      error("release-nudge.yaml must contain the six expected image keys")
    elif any(.[]; type != "string") then
      error("release-nudge.yaml image values must be strings")
    elif any(.[]; test($pattern) | not) then
      error("Seed the PoC operand pins with @sha256 digests from their push builds before running L3")
    elif ($require_poc_repositories == "true") and
      ((.RELATED_IMAGE_ODH_MODEL_REGISTRY_IMAGE |
          startswith("quay.io/redhat-user-workloads/open-data-hub-tenant/poc-model-registry@") | not)
      or (.RELATED_IMAGE_ODH_MODEL_REGISTRY_JOB_ASYNC_UPLOAD_IMAGE |
          startswith("quay.io/redhat-user-workloads/open-data-hub-tenant/poc-model-registry-async-upload@") | not)) then
      error("The two PoC operand pins must point to their managed PoC image repositories")
    else
      to_entries[] | "\(.key)=\(.value)"
    end
' "$nudge_file" > "$overlay/params.env"

{
    printf 'RELATED_IMAGE_ODH_MODEL_REGISTRY_OPERATOR_IMAGE=%s\n' "$operator_image"
    printf '%s\n' 'RELATED_IMAGE_RHAI_AI_HUB_CATALOG_IMAGE=' \
        'CATALOG_DATA_IMAGE_STREAM_SOURCE=' 'BENCHMARK_DATA_IMAGE_STREAM_SOURCE='
} >> "$overlay/params.env"

oc kustomize "$overlay"
