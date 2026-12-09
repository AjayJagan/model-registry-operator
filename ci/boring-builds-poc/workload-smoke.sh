#!/usr/bin/env bash
set -euo pipefail

images_file=${1:?Supply the Snapshot image JSON}
namespace=opendatahub
job=l3-async-upload-smoke
image=$(jq -er '."async-upload"' "$images_file")

check_manifest_marker() {
    local resource=$1 file=$2 expected live
    expected=$(sed -n 's/^    ci.poc.opendatahub.io\/manifest-revision-proof: //p' "$file")
    if [[ -n $expected ]]; then
        live=$(oc get "$resource" -o json | jq -er '.metadata.annotations["ci.poc.opendatahub.io/manifest-revision-proof"]')
        [[ $live == "$expected" ]]
        printf 'Verified Snapshot manifest on %s: %s\n' "$resource" "$live"
    fi
}
check_manifest_marker crd/aihubs.components.platform.opendatahub.io "$MODULE_DIR/aihub/components.platform.opendatahub.io_aihubs.yaml"
check_manifest_marker clusterrole/aihub-manager-role "$MODULE_DIR/aihub/rbac/role.yaml"

oc -n "$namespace" port-forward deployment/model-catalog 18080:8080 >/tmp/l3-catalog-port-forward.log 2>&1 &
forward_pid=$!
trap 'kill "$forward_pid" 2>/dev/null || true' EXIT
curl --retry 10 --retry-connrefused --retry-delay 2 --max-time 10 --fail --silent --show-error \
    http://127.0.0.1:18080/api/model_catalog/v1/sources |
    jq -e '.items | type == "array"' >/dev/null
echo "Model catalog listed sources successfully"

jq -n --arg job "$job" --arg image "$image" '
  {
    apiVersion: "batch/v1", kind: "Job",
    metadata: {name: $job},
    spec: {
      backoffLimit: 0, activeDeadlineSeconds: 240,
      template: {spec: {
        restartPolicy: "Never", automountServiceAccountToken: false,
        imagePullSecrets: [{name: "boring-builds-poc-async-upload-pull"}],
        securityContext: {runAsNonRoot: true, seccompProfile: {type: "RuntimeDefault"}},
        containers: [{
          name: "async-upload", image: $image, args: ["--help"],
          securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: ["ALL"]}}
        }]
      }}
    }
  }
' | oc -n "$namespace" create -f -

deadline=$((SECONDS + 270))
while (( SECONDS < deadline )); do
    result=$(oc -n "$namespace" get job "$job" -o json |
        jq -r '[.status.conditions[]? | select(.status == "True" and (.type == "Complete" or .type == "Failed"))][0].type // ""')
    case $result in
        Complete)
            output=$(oc -n "$namespace" logs "job/$job")
            grep -Fq -- '--source-type' <<< "$output"
            printf 'Async-upload CLI ran from %s\n' "$image"
            exit 0
            ;;
        Failed)
            oc -n "$namespace" logs "job/$job" || true
            exit 1
            ;;
    esac
    sleep 5
done
oc -n "$namespace" describe job "$job"
echo "Timed out waiting for the async-upload smoke job" >&2
exit 1
