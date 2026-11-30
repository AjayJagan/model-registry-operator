# AI Hub L3 PoC

This branch builds the candidate operator in the `boring-builds-poc` application
in `open-data-hub-tenant`. The L3 scenario runs on operator PRs to
`AjayJagan/model-registry-operator:boring-builds-poc`. Branch pushes bootstrap
the operator image without provisioning a test cluster.

## Repository inputs

- `.tekton/` contains the branch-scoped operator builds. The build service
  account and managed image repository come from [component.yaml](component.yaml).
  Check that the Component's image repository is
  `quay.io/redhat-user-workloads/open-data-hub-tenant/poc-ai-hub-operator` when
  onboarding it.
- [release-nudge.yaml](../../release-nudge.yaml) uses JSON syntax, which is valid
  YAML and lets the runner read and validate it with jq. Its initial Model
  Registry and async-upload pins are published ODH images. Replace those
  two with the sandbox pullspecs after the first successful operand push
  builds. PostgreSQL, the proxy, and catalog data stay pinned.
- After confirming the tenant's legacy nudging path, direct each PoC operand
  Component's `spec.build-nudges-ref` to `poc-ai-hub-operator`. Limit Renovate
  file matching to `^release-nudge\.yaml$` and check that the bot targets the
  PoC branch and changes only the expected image. In this tenant, creating
  a namespace-wide `NudgeConfig` is a separate migration.

## Scenario configuration

Register [its.yaml](its.yaml) after supplying these parameters under
`spec.params`. Use a digest-pinned Boring Build image whose entrypoint exits
with the test result. It gets the hosted cluster's `KUBECONFIG`, the namespace in
`AIHUB_NAMESPACE`, `SOURCE_REVISION`, and `OPERATOR_IMAGE`. The runner invokes the
operator checks after the baseline and fails the task if either exits nonzero.

- `baseline-image` and the approved `hcp-cluster-profile`,
  `hcp-management-cluster`, and `hcp-releases`. The releases parameter accepts
  OpenShift CI release JSON, for example
  `{"latest":{"release":{"channel":"stable","version":"4.22","architecture":"multi"}}}`.
- `upload-source-uri` and `upload-repository`. Use a small test model at a
  reachable URI and a dedicated sandbox OCI repository. The upload tag is
  unique per run.
- `image-pull-secret` and `upload-credentials-secret` refer to separate
  dockerconfigjson Secrets. The default names are
  `boring-builds-poc-image-pull` and `boring-builds-poc-upload-registry`.
  Use a pull-only credential for the build images and a push/pull credential
  scoped to the upload fixture repository. Keep credentials in the app
  namespace and configure expiry or retention on the upload repository.
- The integration runner must be able to provision and reclaim HCP clusters
  using the chosen profile. The pipeline uses the kubeconfig Secret returned
  by the provisioning task and deletes the claim created by the run.

The operator checks exercise a registry metadata create/read and an
async-upload job. They verify the registry container image, the uploaded
OCI artifact, and the corresponding Model Registry metadata.

To render the exact overlay locally without a cluster connection, run
`ci/boring-builds-poc/render.sh <candidate-image-at-digest>` from the repository.
