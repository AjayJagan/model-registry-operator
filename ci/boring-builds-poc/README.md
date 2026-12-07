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
- [release-nudge.yaml](../../release-nudge.yaml) uses JSON syntax, which is valid
  YAML and lets the runner validate it with jq. Before running L3 or enabling
  nudges, append the actual `@sha256:…` digests from the operand push builds.
  Check that each repository matches its build's `IMAGE_URL`. PostgreSQL, the
  proxy, and catalog data are pinned install dependencies.
- After confirming the tenant's legacy nudging path, direct each PoC operand
  Component's `spec.build-nudges-ref` to `poc-ai-hub-operator`. Limit Renovate
  file matching to `^release-nudge\.yaml$` and check that the bot targets the
  PoC branch and changes only the expected image. In this tenant, creating
  a namespace-wide `NudgeConfig` is a separate migration.

## Integration test scenario

[its.yaml](its.yaml) resolves the [smoke PipelineRun](l3-smoke-pipelinerun.yaml).
It prints the operator image and a placeholder message for each test suite.

The [HCP PipelineRun](l3-pipelinerun.yaml) runs the shared baseline on a provisioned cluster. It needs these scenario parameters under `spec.params`.

- The approved `hcp-cluster-profile`, `hcp-management-cluster`, and
  `hcp-releases`. The releases parameter accepts OpenShift CI release JSON,
  for example
  `{"latest":{"release":{"channel":"stable","version":"4.22","architecture":"multi"}}}`.
- The install step uses the existing pull-only credentials for the PoC
  operator and Model Registry service on their HCP Deployments. The TCK
  verifies the async-upload image pin without launching the job.
- The integration runner must be able to provision and reclaim HCP clusters
  using the chosen profile. The pipeline uses the kubeconfig Secret returned
  by the provisioning task and deletes the claim created by the run.

The HCP run builds `odh-platform-tools` at commit
`06d50c6b604ccb479e76088b4d448e8d14c72afc`. It stages the PR overlay with the
candidate operator digest and operand pins, then lints and deploys
[module.yaml](module.yaml) with the CLI. The installer applies the module
instance after the controller rolls out.

After installation, the HCP run executes the shared module TCK from
`odh-platform-utilities` at commit `e3dbeec54938674a76917acbaf4d28bb2f4467ff`.
The standalone install supplies a synthetic platform version and the applications
namespace, which the platform orchestrator normally supplies. The TCK checks
deployment fidelity and AI Hub status, including the expected operator image and
operand pins. The module-specific test step is still a placeholder.

To render the exact overlay locally without a cluster connection, run
`ci/boring-builds-poc/render.sh <candidate-image-at-digest>` from the repository.
