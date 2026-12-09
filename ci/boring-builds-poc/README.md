# Model Registry L3 without nudging

This experiment uses a real async-upload push Snapshot from the
`boring-builds-poc` Konflux application. It keeps the existing nudge
configuration and PR gate on their original branches.

## Snapshot and test inputs

The [PipelineRun](l3-pipelinerun.yaml) accepts a Snapshot triggered by
`poc-model-registry-async-upload` on a push. It checks that the Snapshot
contains exactly one image for each of the operator, registry service, and
async-upload job and that each comes from its expected fork and PoC image
repository. All three must use digest references. The test reuses the
operator image already in the Snapshot and injects the operand digests at
install time. The four support image pins in
[support-images.env](support-images.env) are fixed test inputs.

The pipeline lints and installs the candidate with `odh-platform-tools`,
runs its shared baseline on HCP, checks the deployed model catalog image,
and reclaims the temporary cluster. The baseline checks the exact
async-upload image in the operator configuration. Exercising an upload
requires a functional test.

## Manual experiment

Register a separate manual IntegrationTestScenario in `boring-builds-poc`
that resolves the PipelineRun at the experiment commit. Set
`poc-config-revision` to that same commit and supply the existing approved HCP
profile, management cluster, and release parameters. The config revision
selects the PoC install and test files. The three artifact digests come from
the operand Snapshot.

Trigger the scenario on an async-upload push Snapshot with all three
components. The run logs the selected digests before provisioning. This
experiment checks Snapshot-to-L3 wiring. Automatic scheduling, required
release gating, and downstream promotion require separate verification.

To inspect the rendered manifests locally, run
`ci/boring-builds-poc/render.sh <snapshot-images.json>`. Use the JSON object
printed by the pipeline, with keys `operator`, `registry`, and `async-upload`.
