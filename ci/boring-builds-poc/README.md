# Model Registry L3 PR gate experiment

The manual push PoC proved that a Konflux Snapshot can supply the exact
operator, registry service, and async-upload digests without nudges.
This branch extends the same pipeline to native component PR Snapshots
targeting the disposable `boring-builds-poc-l3-validation` branch.

Use the three PoC component contexts on a single integration scenario in
`boring-builds-poc`. The contexts also match push events. The pipeline
filters out pushes and other branches before provisioning. On the validation
branch it requires all three component digests, deploys them on HCP,
runs the shared module baseline, calls the model catalog sources API,
and starts the exact async-upload job image with `--help`. The smoke
checks startup and its CLI. A test that transfers model data would also
need storage and a registry instance fixture.

Require the native Konflux check on the originating PR's protected target
branch. Missing inputs, failed tests, and infrastructure errors in the
validation path fail the check. Neither PR builds nor passing L3 runs
publish a new GCL entry. Peer images in a native Snapshot are push-build
candidates. An L3 pass is evidence for the exact tested image combination.


The L3 runner checks out its own scripts at the trusted scenario revision.
It separately fetches the Snapshot operator source revision and stages its
install overlay and module instance manifest. The candidate image and
install manifests therefore come from the same source revision.

Pushes to the two disposable comparison branches also run L3. The
fast-forward branch receives the exact PR commit, while the merge-commit
branch receives a new Git commit with the same tree.
