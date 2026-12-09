# Generic module TCK harness

This directory contains the reusable inner harness and the module
configuration fixtures for the boring-builds POC.

The caller provides an already reachable cluster through `KUBECONFIG` and
supplies these environment variables:

- `MODULE_DEFINITION` — fresh or authored `PlatformModuleDefinition` path;
- `INSTANCE_MANIFEST` — optional test-owned module fixture;
- `RELATED_IMAGES_FILE` — canonical `relatedImages` YAML input;
- `OPERATOR_IMAGE` — the Snapshot controller image, exported as the
  controller-image source variable;
- `MODULE_NAME` and `MODULE_NAMESPACE`;
- `PLATFORM_VERSION` and optional `PLATFORM_TYPE`;
- `ARTIFACTS_DIR`; and
- the timeout variables.

`run.sh` performs the common sequence:

```text
module lint -> module deploy --wait -> module test -> module undeploy
```

The deploy and test commands are intentionally delegated to
`odh-platform-tools`, whose test command delegates the live checks to the
shared utilities TCK. The `module undeploy` call runs from an exit trap after a
successful deployment, including when the TCK fails.

A module-specific outer pipeline remains responsible for source checkout,
image-source preparation, cluster provisioning, pull credentials, and final
cluster reclamation. Other module operators can reuse this harness by
providing their own definition, instance fixture, and related-image adapter.

`local-pipelinerun.yaml` is a non-Konflux simulation fixture. It clones the
pushed module revision, creates an in-cluster kubeconfig from the TaskRun
service account, runs the harness, and omits Snapshot/HCP provisioning. It
requires a temporary service account with the permissions needed by
platform-tools; remove that account and its bindings after the run.

Build the tools image with `Dockerfile.platform-tools` and use a digest-pinned
reference in real CI. The defaults in the example PipelineRun are temporary
POC values and are not release references.
