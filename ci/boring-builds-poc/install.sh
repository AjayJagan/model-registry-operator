#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${KUBECONFIG:?Set the provisioned HCP cluster kubeconfig}"
: "${PLATFORM_VERSION:?Set the standalone platform fixture version}"

: "${PLATFORM_TOOLS:?Set the path to the odh-platform-tools binary}"

module_dir=${1:?Supply a directory for the staged module}
manifests_root=${3:?Supply the Snapshot operator manifest source}
mkdir "$module_dir"
bash ci/boring-builds-poc/render.sh "${2:?Supply the Snapshot image JSON file}" "$module_dir/aihub" "$manifests_root"
cp ci/boring-builds-poc/module.yaml "$module_dir/module.yaml"
jq -Rn '
  {relatedImages: [inputs | select(startswith("RELATED_IMAGE_")) |
    capture("^(?<name>[^=]+)=(?<value>.+)$")]}
' < "$module_dir/aihub/params.env" > "$module_dir/related-images.yaml"

"$PLATFORM_TOOLS" module lint --config "$module_dir/module.yaml"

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
    create_pull_secret boring-builds-poc-async-upload-pull "$poc_registry/poc-model-registry-async-upload" /poc/pull/async-upload.json
fi

"$PLATFORM_TOOLS" module deploy --kubeconfig "$KUBECONFIG" \
    --config "$module_dir/module.yaml" --namespace opendatahub \
    --platform-version "$PLATFORM_VERSION" --related-images-file "$module_dir/related-images.yaml"

if [[ -d /poc/pull ]]; then
    oc -n opendatahub patch deployment aihub-controller-manager --type=strategic \
        -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"boring-builds-poc-operator-pull"}]}}}}'
fi
oc wait crd/aihubs.components.platform.opendatahub.io --for=condition=Established --timeout=2m
oc -n opendatahub rollout status deploy/aihub-controller-manager --timeout=10m
oc apply -f "$manifests_root/config/samples/aihub/aihub_v1alpha1_aihub.yaml"
if [[ -d /poc/pull ]]; then
    wait_for_deployment() {
        local deployment=$1 deadline=$((SECONDS + 300)) existing
        while :; do
            existing=$(oc -n opendatahub get "deployment/$deployment" --ignore-not-found -o name)
            if [[ -n $existing ]]; then
                return
            fi
            if (( SECONDS >= deadline )); then
                oc get aihub/default-aihub -o json | jq '.status.conditions' >&2
                echo "Timed out waiting for the $deployment Deployment" >&2
                return 1
            fi
            sleep 5
        done
    }
    for child in catalog-controller-manager model-registry-operator-controller-manager; do
        wait_for_deployment "$child"
        oc -n opendatahub patch deployment "$child" --type=strategic \
            -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"boring-builds-poc-operator-pull"}]}}}}'
    done
    wait_for_deployment model-catalog
    oc -n opendatahub patch deployment model-catalog --type=strategic \
        -p '{"spec":{"template":{"spec":{"imagePullSecrets":[{"name":"boring-builds-poc-operator-pull"},{"name":"boring-builds-poc-registry-pull"}]}}}}'
fi
oc wait aihub/default-aihub --for=condition=Ready --timeout=15m
