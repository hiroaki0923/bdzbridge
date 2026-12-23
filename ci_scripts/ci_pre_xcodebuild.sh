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
# Like ci_post_clone.sh, it has to live in ci_scripts at the root of the repository.
set -eu

# A Test action is two: its tests are built first (build-for-testing), and run in an environment of their own
# (test-without-building), which has no source to test here.
case "${CI_XCODEBUILD_ACTION:-}" in
    archive | build-for-testing) ;;
    *) exit 0 ;;
esac

cd "$(dirname "$0")/../app"

# ci_post_clone.sh has generated the project over the committed one, so what git finds changed is where the two
# do not agree. One group's identifier is random on every run, which is why the lines with TEMP_ are left out. Only
# a pull request is held to it: an archive is made from the generated project either way.
if [ "$CI_XCODEBUILD_ACTION" = build-for-testing ]; then
    echo "--- the committed project against project.yml"
    if ! git diff --ignore-matching-lines=TEMP_ --exit-code -- BDBridge.xcodeproj BDBridge/Info.plist; then
        echo "app/BDBridge.xcodeproj or app/BDBridge/Info.plist no longer matches app/project.yml;" \
             "run 'xcodegen generate' in app/ and commit them" >&2
        exit 1
    fi
fi

echo "--- RecorderKit: swift test"
(cd RecorderKit && swift test)

# A worker for each core, each test in a process of its own: most of the model's tests' time is spent waiting. What
# is printed is a line for each test as it is done, and then the whole output of each one that failed.
echo "--- RecBridgeModel: swift test --parallel"
(cd RecBridgeModel && swift test --parallel)
