#!/bin/bash

cd "$(dirname "$0")" || exit 1
cd .. || exit 1

"$PWD/Script/lint.sh" || exit 1

SCHEME="Example"
WORKSPACE="Example.xcworkspace"

WATCH_SCHEME="ExampleWatch Watch App"

DERIVED_DATA_ARGS=()
if [ -n "${DERIVED_DATA_PATH:-}" ]; then
	DERIVED_DATA_ARGS=(-derivedDataPath "$DERIVED_DATA_PATH")
fi

# run_xcodebuild <label> <xcodebuild arguments...>
function run_xcodebuild() {
	LABEL=$1
	shift
	echo "[*] $LABEL"
	if command -v xcbeautify >/dev/null 2>&1; then
		xcodebuild "$@" "${DERIVED_DATA_ARGS[@]+"${DERIVED_DATA_ARGS[@]}"}" \
			CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
			| xcbeautify --disable-logging
		EXIT_CODE=${PIPESTATUS[0]}
	else
		xcodebuild "$@" "${DERIVED_DATA_ARGS[@]+"${DERIVED_DATA_ARGS[@]}"}" \
			CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
		EXIT_CODE=$?
	fi
	echo "[*] finished with exit code $EXIT_CODE"
	if [ "$EXIT_CODE" -ne 0 ]; then
		echo "[!] failed: $LABEL"
		exit 1
	fi
}

function test_build() {
	DESTINATION=$1
	run_xcodebuild "test build for $DESTINATION" \
		-scheme "$SCHEME" -workspace "$WORKSPACE" -destination "$DESTINATION"
}

# The Mac Catalyst test target is only compiled by build-for-testing; a plain
# build never touches it. Code coverage stays off: with it on, linking the
# cmark-gfm package product fails with an undefined ___llvm_profile_runtime.
function test_build_for_testing() {
	DESTINATION=$1
	run_xcodebuild "build-for-testing for $DESTINATION" \
		build-for-testing -enableCodeCoverage NO \
		-scheme "$SCHEME" -workspace "$WORKSPACE" -destination "$DESTINATION"
}

function test_build_watch() {
	DESTINATION=$1
	run_xcodebuild "watch build for $DESTINATION" \
		-scheme "$WATCH_SCHEME" -workspace "$WORKSPACE" -destination "$DESTINATION"
}

test_build "generic/platform=macOS"
test_build "generic/platform=macOS,variant=Mac Catalyst"
test_build "generic/platform=iOS"
test_build "generic/platform=iOS Simulator"
test_build "generic/platform=xrOS"
test_build "generic/platform=xrOS Simulator"
test_build_for_testing "platform=macOS,variant=Mac Catalyst"
test_build_watch "generic/platform=watchOS"
test_build_watch "generic/platform=watchOS Simulator"
