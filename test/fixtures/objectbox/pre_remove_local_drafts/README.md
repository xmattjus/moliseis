# Populated store before removing local drafts

The closed ObjectBox store was written and reopened with the generated bindings
at commit `433de34b5979e80c64246b52ead662f9ca003c06`.
`objectbox-model.json` is the producer's exact generated model. The producer
opened a copy of the pre-Admin fixture, retained its unrelated data, wrote and
verified all four legacy rows, then compressed the closed database. The old
bindings reopened a fresh copy and verified each row again before removal.

The application support tree contains two different synthetic PNGs at the paths
recorded in the Public and Admin staged asset rows. The filenames are their
SHA-1 digests. The surviving rows include settings with a cursor and last sync,
City 71, its all-day Event 72, and its Place 73.

To regenerate, copy `produce.dart.txt` to
`test/data/produce_remove_local_drafts_fixture_test.dart` in a checkout of the
producer commit. Set `MOLISE_PR67_FIXTURE` to an empty output directory, copy
the producer's `lib/generated/objectbox-model.json` there and run the test
using the local ObjectBox library for that checkout.
