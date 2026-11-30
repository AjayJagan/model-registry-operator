#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${KUBECONFIG:?Set the provisioned HCP cluster kubeconfig}"
: "${OPERATOR_IMAGE:?Set the candidate operator pullspec}"

rendered=$(mktemp)
trap 'rm -f "$rendered"' EXIT
bash ci/boring-builds-poc/render.sh "$OPERATOR_IMAGE" > "$rendered"

# Carry only the sandbox pull credentials over to the ephemeral cluster.
if [[ -r /poc/pull/.dockerconfigjson ]]; then
    auth_dir=$(mktemp -d)
    trap 'rm -rf "$auth_dir"; rm -f "$rendered"' EXIT
    oc -n openshift-config get secret pull-secret -o json |
        jq -er '.data[".dockerconfigjson"] | @base64d' > "$auth_dir/current.json"
    jq -se '.[0] * .[1]' "$auth_dir/current.json" /poc/pull/.dockerconfigjson > "$auth_dir/.dockerconfigjson"
    oc -n openshift-config set data secret/pull-secret --from-file="$auth_dir/.dockerconfigjson" >/dev/null
fi

oc create namespace opendatahub --dry-run=client -o yaml | oc apply -f -
oc apply -f "$rendered"
oc wait crd/aihubs.components.platform.opendatahub.io --for=condition=Established --timeout=2m
oc -n opendatahub rollout status deploy/aihub-controller-manager --timeout=10m
oc apply -f config/samples/aihub/aihub_v1alpha1_aihub.yaml
oc wait aihub/default-aihub --for=condition=Ready --timeout=15m
oc wait crd/modelregistries.modelregistry.opendatahub.io --for=condition=Established --timeout=2m
oc -n opendatahub apply -k config/samples/postgres-auto
for attempt in {1..60}; do
    if oc -n opendatahub get deploy/modelregistry-sample >/dev/null 2>&1; then
        break
    fi
    sleep 5
done
oc -n opendatahub rollout status deploy/modelregistry-sample --timeout=10m
