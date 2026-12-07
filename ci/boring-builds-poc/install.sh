#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${KUBECONFIG:?Set the provisioned HCP cluster kubeconfig}"
: "${OPERATOR_IMAGE:?Set the candidate operator pullspec}"
: "${PLATFORM_VERSION:?Set the standalone platform fixture version}"

rendered=$(mktemp)
trap 'rm -f "$rendered"' EXIT
bash ci/boring-builds-poc/render.sh "$OPERATOR_IMAGE" > "$rendered"

oc create namespace opendatahub --dry-run=client -o yaml | oc apply -f -

create_pull_secret() {
    local name=$1 repo=$2 config=$3
    jq -e --arg repo "$repo" '
      .auths[$repo] as $entry | select($entry != null) | {auths:{($repo):$entry}}
    ' "$config" |
        oc -n opendatahub create secret generic "$name" \
            --type=kubernetes.io/dockerconfigjson \
            --from-file=.dockerconfigjson=/dev/stdin --dry-run=client -o yaml |
        oc -n opendatahub apply --server-side -f -
}

if [[ -d /poc/pull ]]; then
    poc_registry=quay.io/redhat-user-workloads/open-data-hub-tenant
    create_pull_secret boring-builds-poc-operator-pull "$poc_registry/poc-ai-hub-operator" /poc/pull/operator.json
    create_pull_secret boring-builds-poc-registry-pull "$poc_registry/poc-model-registry" /poc/pull/model-registry.json
fi

# Supply the platform inputs an orchestrator would normally inject.
oc -n opendatahub create configmap odh-modelregistry-config \
    --from-literal="platformVersion=$PLATFORM_VERSION" --dry-run=client -o yaml | oc apply -f -
oc apply -f "$rendered"
oc -n opendatahub set env deployment/aihub-controller-manager APPLICATIONS_NAMESPACE=opendatahub
if [[ -d /poc/pull ]]; then
    oc -n opendatahub patch deployment aihub-controller-manager --type=strategic \
        -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"boring-builds-poc-operator-pull"}]}}}}'
fi
oc wait crd/aihubs.components.platform.opendatahub.io --for=condition=Established --timeout=2m
oc -n opendatahub rollout status deploy/aihub-controller-manager --timeout=10m
oc apply -f config/samples/aihub/aihub_v1alpha1_aihub.yaml
if [[ -d /poc/pull ]]; then
    deadline=$((SECONDS + 300))
    while :; do
        catalog=$(oc -n opendatahub get deployment/model-catalog --ignore-not-found -o name)
        if [[ -n $catalog ]]; then
            break
        fi
        if (( SECONDS >= deadline )); then
            echo "Timed out waiting for the model-catalog Deployment" >&2
            exit 1
        fi
        sleep 5
    done
    oc -n opendatahub patch deployment model-catalog --type=strategic \
        -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"boring-builds-poc-operator-pull"},{"name":"boring-builds-poc-registry-pull"}]}}}}'
fi
oc wait aihub/default-aihub --for=condition=Ready --timeout=15m
