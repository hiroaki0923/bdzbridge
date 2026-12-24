#!/bin/sh
# Xcode Cloud runs this before each xcodebuild action. Before an archive -- the build that goes to TestFlight
# -- and before the tests of a pull request are built, it runs the tests of RecorderKit and of the model, and their
# failure fails the build.
#
# Their tests are the ones that need nothing but the Mac: the protocol, the decoders, the guide cache
# and the queue, checked against the vectors in docs/port. The app's own tests (BDBridgeTests) need a simulator,
# which is what the Test action of the workflow for pull requests is for, over the scheme BDBridgeUnitTests. The
# workflows themselves are set up in App Store Connect, not here.
#
# It has to be executable, and in ci_scripts beside the Xcode project ("Writing custom build scripts" in Apple's
# documentation of Xcode). In a ci_scripts at the root of the repository it is not found, and that fails nothing: the
# build goes on and is green, with a line in its log, "Pre-Xcodebuild script not found at
# ci_scripts/ci_pre_xcodebuild.sh". So after a change of its place or its name, look in the log of a build for the
# lines this prints.
#
# Xcode Cloud needs no script of the app's for anything else: it signs with what it manages, counts the build number
# up itself, and builds the project as committed, which the pre-commit hook and the iOS app's job on GitHub hold to
# app/project.yml.
set -eu

# A Test action is two: its tests are built first (build-for-testing), and run in an environment of their own
# (test-without-building), which has no source to test here.
case "${CI_XCODEBUILD_ACTION:-}" in
    archive | build-for-testing) ;;
    *) exit 0 ;;
esac

cd "$(dirname "$0")/.."

# Both are run whatever the first came to, so that one build tells of both.
failed=""

echo "--- RecorderKit: swift test"
(cd RecorderKit && swift test) || failed="$failed RecorderKit"

# A worker for each core, each test in a process of its own: most of the model's tests' time is spent waiting. What
# is printed is a line for each test as it is done, and then the whole output of each one that failed.
echo "--- RecBridgeModel: swift test --parallel"
(cd RecBridgeModel && swift test --parallel) || failed="$failed RecBridgeModel"

if [ -n "$failed" ]; then
    echo "--- failed:$failed"
    exit 1
fi
