# AI Hub L3 PoC

This branch builds the candidate operator in the `boring-builds-poc` application
in `open-data-hub-tenant`. The print-only L3 smoke scenario runs after
operator PR builds targeting `AjayJagan/model-registry-operator:boring-builds-poc`.
The two operand Components have push pipelines only.

## Repository inputs

- `.tekton/` contains the branch-scoped operator builds. [component.yaml](component.yaml)
  requests a Konflux-managed private image repository. Before the first push
  build, confirm the Component's repository matches the operator build output
  repository in `.tekton/`.
- Build the two PoC operands from `AjayJagan/model-registry:boring-builds-poc`.
  Use `quay.io/redhat-user-workloads/open-data-hub-tenant/poc-model-registry` for the root
  Dockerfile and `quay.io/redhat-user-workloads/open-data-hub-tenant/poc-model-registry-async-upload`
  for the `jobs/async-upload` build context.
- `release-nudge.yaml` is the automatically maintained Konflux value source.
  Every value must be a valid `@sha256:<64-hex-digit>` reference.
- [release-nudge.yaml.public](../../release-nudge.yaml.public) is the public-image
  fixture for testing outside Konflux. Select it with `NUDGE_FILE` (the local
  Tekton simulation already does this). For the local overlay renderer, also
  set `REQUIRE_POC_REPOSITORIES=false` to disable the Konflux-private repository
  assertions:

  ```bash
  NUDGE_FILE=release-nudge.yaml.public REQUIRE_POC_REPOSITORIES=false \
    bash ci/boring-builds-poc/render.sh <operator-image-at-digest>
  ```
- [../module-tck/related-images.yaml](../module-tck/related-images.yaml) is the human-maintained canonical
  expected-image list. It owns the expected names and is always present in the
  repository; its JSON syntax is valid YAML. The preparation script reads each
  name from this file, finds the matching value in the configured nudge file, and
  writes the values into the workspace copy before platform-tools consumes it.
  The Snapshot operator image is supplied separately to the controller-image
  token. PostgreSQL, the proxy, and catalog data are pinned install
  dependencies.
- `../module-tck/module.yaml` is the authored `PlatformModuleDefinition` used by the POC.
  Its name is intentionally `modelregistry`: platform-tools derives the
  release-handshake ConfigMap name as `odh-modelregistry-config`, which is the
  ConfigMap read by the AI Hub controller.
- `../module-tck/instance.yaml` is the test-owned `AIHub/default-aihub` fixture. The generic
  TCK creates and UID-safely removes it; `module deploy` does not create it.
- After confirming the tenant's legacy nudging path, direct each PoC operand
  Component's `spec.build-nudges-ref` to `poc-ai-hub-operator`. Limit Renovate
  file matching to `^release-nudge\.yaml$` and check that the bot targets the
  PoC branch and changes only the expected image. In this tenant, creating
  a namespace-wide `NudgeConfig` is a separate migration.

## Generic module harness

`../module-tck/run.sh` is the reusable inner harness ported from the generic
module POC. It runs:

1. `odh-platform-tools module lint`;
2. `odh-platform-tools module deploy --wait`;
3. `odh-platform-tools module test --instance` using the shared utilities TCK;
4. JSON, JUnit, and diagnostics artifact collection; and
5. `odh-platform-tools module undeploy` cleanup.

`Dockerfile.platform-tools` builds the pinned tools image used by the harness.
The Konflux-specific outer pipeline still owns Snapshot validation, HCP
provisioning, pull credentials, and HCP reclamation. The image-source
preparation never creates a new related-image list; it refreshes the committed
canonical file in the workspace.

## Integration test scenario

[its.yaml](its.yaml) currently resolves the [smoke PipelineRun](l3-smoke-pipelinerun.yaml),
which is intentionally cheap and print-only. The cluster-backed
[l3-pipelinerun.yaml](l3-pipelinerun.yaml) now uses the generic module harness
and is the path to enable when HCP scenario parameters are available.

The [HCP PipelineRun](l3-pipelinerun.yaml) is the starting point for a future
cluster-backed test. It needs these scenario parameters under `spec.params`.

- The approved `hcp-cluster-profile`, `hcp-management-cluster`, and
  `hcp-releases`. The releases parameter accepts OpenShift CI release JSON,
  for example
  `{"latest":{"release":{"channel":"stable","version":"4.22","architecture":"multi"}}}`.
- Deployment uses the generated pull-only secrets for the three PoC image
  repositories. `image-pull-secret` can supply an additional dockerconfigjson
  Secret. The default name is `boring-builds-poc-image-pull`.
- The integration runner must be able to provision and reclaim HCP clusters
  using the chosen profile. The pipeline uses the kubeconfig Secret returned
  by the provisioning task and deletes the claim created by the run.

The cluster-backed PipelineRun keeps the Konflux Snapshot and HCP lifecycle
steps, but deployment and verification are handled by platform-tools and the
shared utilities TCK. The POC preserves HCP reclamation in `finally`; the
module harness cleans up a successful install. On failure, the disposable
HCP run keeps the module in place for diagnostics before reclaiming the cluster.

The AI Hub overlay also contains the Catalog CRD. Platform-tools undeploy
removes the definition-backed AIHub CRD and installation, but deliberately does
not guess ownership of additional CRDs. HCP reclamation removes that remaining
cluster-scoped artifact in the real L3 flow; do not run this POC on a shared
cluster without an explicit secondary-CRD cleanup policy.

To render the exact overlay locally without a cluster connection, run
`ci/boring-builds-poc/render.sh <candidate-image-at-digest>` from the repository.

## Failure diagnostics

On an HCP test failure, the final task collects workload status, events,
and pod logs from `opendatahub` and runs the standard OpenShift must-gather
before reclaiming HCP. The TCK writes JUnit to a per-run workspace so the
final task can include it when available.

To enable failure comments in the [PoC HCP scenario](its-odh-l3-report.yaml),
set `diagnostics-oci-repo` to a private PoC OCI repository and supply its
dockerconfigjson credential in `boring-builds-poc-l3-artifact-push`. After an
ORAS upload, the shared `pull-request-comment` StepAction posts the result,
JUnit summary when available, and artifact retrieval instructions. When upload
is unavailable, the Konflux check still reports the result.

The two trusted final tasks supply `commenter-token` from
`boring-builds-poc-pr-commenter` through their task-level Pod templates.
Keep the GitHub token scoped to the PoC fork.
