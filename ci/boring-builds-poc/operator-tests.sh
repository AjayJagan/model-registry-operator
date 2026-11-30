#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${KUBECONFIG:?Set the provisioned HCP cluster kubeconfig}"
: "${UPLOAD_SOURCE_URI:?Set a URI for the small test artifact}"
: "${UPLOAD_REPOSITORY:?Set the sandbox OCI destination repository}"
: "${UPLOAD_BASE_IMAGE:?Set the digest-pinned upload base image}"
: "${PIPELINERUN_UID:?Set the PipelineRun UID for the upload tag}"

namespace=opendatahub
registry=modelregistry-sample
registry_image=$(jq -er '.RELATED_IMAGE_ODH_MODEL_REGISTRY_IMAGE' release-nudge.yaml)
upload_image=$(jq -er '.RELATED_IMAGE_ODH_MODEL_REGISTRY_JOB_ASYNC_UPLOAD_IMAGE' release-nudge.yaml)

oc -n "$namespace" get deploy "$registry" -o json |
    jq -e --arg image "$registry_image" '.spec.template.spec.containers | any(.name == "rest-container" and .image == $image)' >/dev/null
registry_port=$(oc -n "$namespace" get svc "$registry" -o json |
    jq -er '.spec.ports[] | select(.name == "https-api") | .port')
registry_host="$registry.$namespace.svc"

oc -n "$namespace" create serviceaccount poc-upload
oc -n "$namespace" create rolebinding poc-upload --role="registry-user-$registry" \
    --serviceaccount="$namespace:poc-upload"
oc -n "$namespace" create configmap poc-registry-ca
oc -n "$namespace" annotate configmap/poc-registry-ca service.beta.openshift.io/inject-cabundle=true
oc -n "$namespace" wait configmap/poc-registry-ca "--for=jsonpath={.data.service-ca\.crt}" --timeout=2m

# The upload Job reaches the service over TLS as the registry-scoped service account.
cat <<POLICY | oc -n "$namespace" apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: poc-upload-to-registry
spec:
  podSelector:
    matchLabels:
      app: $registry
      component: model-registry
      app.kubernetes.io/name: $registry
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              batch.kubernetes.io/job-name: my-async-upload-job
      ports:
        - protocol: TCP
          port: $registry_port
POLICY

auth_dir=$(mktemp -d)
oc -n "$namespace" port-forward "svc/$registry" "18443:$registry_port" >"$auth_dir/forward.log" 2>&1 &
forward_pid=$!
trap 'kill "$forward_pid" 2>/dev/null || true; rm -rf "$auth_dir"' EXIT
oc -n "$namespace" get configmap/poc-registry-ca -o json |
    jq -er '.data["service-ca.crt"]' > "$auth_dir/ca.pem"
token=$(oc -n "$namespace" create token poc-upload --duration=30m)
printf 'Authorization: Bearer %s\n' "$token" > "$auth_dir/header"
unset token
api="https://$registry_host:$registry_port/api/model_registry/v1alpha3"

registry_request() {
    curl --fail --silent --show-error --noproxy "*" --cacert "$auth_dir/ca.pem" \
        --connect-to "$registry_host:$registry_port:127.0.0.1:18443" \
        --header "@$auth_dir/header" "$@"
}

registry_request --retry 30 --retry-delay 2 --retry-all-errors --max-time 10 \
    "$api/registered_models" >/dev/null
model_id=$(registry_request --max-time 30 -X POST \
    -H 'Content-Type: application/json' -d '{"name":"poc-registry-round-trip"}' "$api/registered_models" | jq -er '.id')
registry_request --max-time 30 "$api/registered_models/$model_id" |
    jq -e '.name == "poc-registry-round-trip"' >/dev/null
echo "Model Registry metadata round trip passed"

if [[ ! $UPLOAD_REPOSITORY =~ ^[a-z0-9.:-]+/[a-z0-9._/-]+$ ||
      $UPLOAD_REPOSITORY == quay.io/opendatahub/* || $UPLOAD_REPOSITORY == quay.io/rhoai/* ]]; then
    echo "Use a dedicated sandbox upload repository without a tag" >&2
    exit 1
fi
destination="$UPLOAD_REPOSITORY:boring-builds-poc-$PIPELINERUN_UID"
oc -n "$namespace" create secret generic poc-upload-source --from-literal=URI="$UPLOAD_SOURCE_URI"
oc -n "$namespace" create secret generic poc-upload-destination \
    --from-file=.dockerconfigjson=/poc/upload/.dockerconfigjson

oc -n "$namespace" process --local -f config/jobs-async-upload/configmap-create-model-template.yaml \
    -p REGISTERED_MODEL_NAME=poc-async-upload -p MODEL_VERSION_NAME=1 \
    -p MODEL_ARTIFACT_NAME=poc-artifact -o yaml | oc -n "$namespace" apply -f -

oc -n "$namespace" process --local -f config/jobs-async-upload/jobs-async-upload-uri-to-oci-template.yaml \
    -p JOB_IMAGE="$upload_image" -p MODEL_SYNC_UPLOAD_INTENT=create_model \
    -p SOURCE_CONNECTION=poc-upload-source -p DESTINATION_CONNECTION=poc-upload-destination \
    -p MODEL_SYNC_REGISTRY_SERVER_ADDRESS="https://$registry_host" \
    -p MODEL_SYNC_REGISTRY_PORT="$registry_port" -p MODEL_SYNC_SOURCE_URI="$UPLOAD_SOURCE_URI" \
    -p MODEL_SYNC_DESTINATION_OCI_URI="$destination" \
    -p MODEL_SYNC_DESTINATION_OCI_BASE_IMAGE="$UPLOAD_BASE_IMAGE" -o json |
    jq '.items[0]
        | .spec.backoffLimit = 0
        | .spec.activeDeadlineSeconds = 600
        | .spec.template.spec.serviceAccountName = "poc-upload"
        | .spec.template.spec.volumes += [{"name":"registry-ca","configMap":{"name":"poc-registry-ca"}}]
        | .spec.template.spec.containers[0].volumeMounts +=
          [{"name":"registry-ca","mountPath":"/poc/registry-ca","readOnly":true}]
        | .spec.template.spec.containers[0].env +=
          [{"name":"MODEL_SYNC_REGISTRY_CUSTOM_CA","value":"/poc/registry-ca/service-ca.crt"}]
        | (.spec.template.spec.containers[0].env[]
          | select(.name == "MODEL_SYNC_DESTINATION_OCI_CREDENTIALS_PATH").value)
          = "/opt/creds/destination/.dockerconfigjson"' |
    oc -n "$namespace" apply -f -

if ! oc -n "$namespace" wait job/my-async-upload-job --for=condition=Complete --timeout=12m; then
    oc -n "$namespace" get job/my-async-upload-job -o wide || true
    exit 1
fi
skopeo inspect --authfile /poc/upload/.dockerconfigjson --raw "docker://$destination" >/dev/null
registry_request --max-time 30 "$api/model_artifacts" |
    jq -e --arg repo "$UPLOAD_REPOSITORY" '
        any(.items[]; .name == "poc-artifact" and (.uri | contains($repo)))' >/dev/null
echo "Async-upload job and Model Registry artifact verification passed"
