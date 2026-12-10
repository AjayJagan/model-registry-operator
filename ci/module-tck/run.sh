#!/usr/bin/env bash
set -euo pipefail

: "${TOOLS_BIN:=/usr/local/bin/odh-platform-tools}"
: "${MODULE_DEFINITION:=ci/module-tck/module.yaml}"
: "${INSTANCE_MANIFEST:=ci/module-tck/instance.yaml}"
: "${RELATED_IMAGES_FILE:=ci/module-tck/related-images.yaml}"
: "${MODULE_NAME:=modelregistry}"
: "${MODULE_NAMESPACE:=opendatahub}"
: "${PLATFORM_VERSION:?Set PLATFORM_VERSION}"
: "${OPERATOR_IMAGE:?Set the Snapshot operator image pullspec}"
: "${PLATFORM_TYPE:=OpenDataHub}"
: "${DEPLOY_TIMEOUT:=10m}"
: "${WAIT_TIMEOUT:=5m}"
: "${TEST_TIMEOUT:=20m}"
: "${CLEANUP_TIMEOUT:=5m}"
: "${ARTIFACTS_DIR:=artifacts}"

mkdir -p "$ARTIFACTS_DIR/diagnostics"

junit_report="$ARTIFACTS_DIR/module-tck.xml"
json_report="$ARTIFACTS_DIR/module-tck.json"
cleanup_report="$ARTIFACTS_DIR/module-undeploy.json"

test -f "$MODULE_DEFINITION"
test -f "$INSTANCE_MANIFEST"
test -f "$RELATED_IMAGES_FILE"

# The controller image comes from the Konflux Snapshot rather than the
# operand release-nudge file. platform-tools resolves the module definition's
# controller image token from this environment value.
export RELATED_IMAGE_ODH_MODEL_REGISTRY_OPERATOR_IMAGE="$OPERATOR_IMAGE"

run_status=0
# Set this before deployment: platform-tools can persist the definition before
# a later render/apply step fails, and undeploy is safe when nothing exists.
cleanup_needed=false

finish() {
    run_status=$?
    set +e

    if [[ "$cleanup_needed" == true && "$run_status" -ne 0 && "${DEFER_FAILED_MODULE_CLEANUP:-false}" == true ]]; then
        printf '%s\n' 'Leaving the failed module on the disposable cluster for L3 diagnostics.'
        exit "$run_status"
    fi

    if [[ "$cleanup_needed" == true ]]; then
        "$TOOLS_BIN" module undeploy "$MODULE_NAME" \
            --timeout "$CLEANUP_TIMEOUT" \
            --output json > "$cleanup_report" 2>&1
        cleanup_status=$?
        if [[ "$run_status" -eq 0 && "$cleanup_status" -ne 0 ]]; then
            run_status=$cleanup_status
        fi
    fi

    exit "$run_status"
}
trap finish EXIT

"$TOOLS_BIN" module lint --config "$MODULE_DEFINITION"

cleanup_needed=true
"$TOOLS_BIN" module deploy \
    --config "$MODULE_DEFINITION" \
    --namespace "$MODULE_NAMESPACE" \
    --platform-version "$PLATFORM_VERSION" \
    --platform-type "$PLATFORM_TYPE" \
    --related-images-file "$RELATED_IMAGES_FILE" \
    --timeout "$DEPLOY_TIMEOUT" \
    --wait \
    --wait-timeout "$WAIT_TIMEOUT"

if "$TOOLS_BIN" module test \
    --config "$MODULE_DEFINITION" \
    --instance "$INSTANCE_MANIFEST" \
    --related-images-file "$RELATED_IMAGES_FILE" \
    --namespace "$MODULE_NAMESPACE" \
    --expected-platform-version "$PLATFORM_VERSION" \
    --expected-platform-type "$PLATFORM_TYPE" \
    --timeout "$TEST_TIMEOUT" \
    --diagnostics-dir "$ARTIFACTS_DIR/diagnostics" \
    --junit-output "$junit_report" \
    --output json > "$json_report"; then
    test_status=0
else
    test_status=$?
fi

if [[ -f "$json_report" ]]; then
    cat "$json_report"
fi
if [[ -f "$junit_report" ]]; then
    printf '\nJUnit report: %s\n' "$junit_report"
    cat "$junit_report"
fi

if [[ "$test_status" -ne 0 ]]; then
    exit "$test_status"
fi
