#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${KUBECONFIG:?Set the provisioned HCP cluster kubeconfig}"
: "${OPERATOR_IMAGE:?Set the candidate operator pullspec}"

nudge_file=${NUDGE_FILE:-release-nudge.yaml}
related_images_file=${RELATED_IMAGES_FILE:-ci/module-tck/related-images.yaml}

# Carry only the sandbox pull credentials over to the ephemeral cluster.
shopt -s nullglob
pull_configs=(/poc/pull/*.json)
shopt -u nullglob
if [[ -r /poc/pull/.dockerconfigjson ]]; then
    pull_configs+=(/poc/pull/.dockerconfigjson)
fi
if ((${#pull_configs[@]})); then
    auth_dir=$(mktemp -d)
    trap 'rm -rf "$auth_dir"' EXIT
    oc -n openshift-config get secret pull-secret -o json |
        jq -er '.data[".dockerconfigjson"] | @base64d' > "$auth_dir/current.json"
    jq -se 'reduce .[] as $config ({}; . * $config)' \
        "$auth_dir/current.json" "${pull_configs[@]}" > "$auth_dir/.dockerconfigjson"
    oc -n openshift-config set data secret/pull-secret --from-file="$auth_dir/.dockerconfigjson" >/dev/null
fi

oc create namespace opendatahub --dry-run=client -o yaml | oc apply -f -
bash ci/boring-builds-poc/nudge-to-related-images.sh \
    "$nudge_file" \
    ci/module-tck/related-images.yaml \
    "$related_images_file" \
    ci/module-tck/module.yaml
