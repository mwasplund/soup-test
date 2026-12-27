#!/bin/bash

# Stop on first error
set -e

ROOT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

soup restore $ROOT_DIR/cpp/test-build/
soup build $ROOT_DIR/cpp/test-build/

TARGET_DIR=$(soup target $ROOT_DIR/cpp/test-build/ 2>&1)

# The test host comes from a checkout of soup next to this repository
soup restore $ROOT_DIR/../soup/code/generate-test/
soup run $ROOT_DIR/../soup/code/generate-test/ -- $ROOT_DIR/cpp/test-build-tests/run-tests.wren $TARGET_DIR/script/bundles.sml
