#!/bin/zsh
# Tests are headless. Only self-addressed synthetic Apple events leave the mocks.
set -euo pipefail
cd "${0:A:h:h}"
/bin/mkdir -p .build
target="$(/usr/bin/uname -m)-apple-macos14.4"
for suite in Run URLDelivery; do
    /usr/bin/xcrun swiftc -swift-version 5 -parse-as-library -target "$target" \
        -warnings-as-errors Sources/Route.swift Sources/ChromeEvents.swift \
        "Tests/$suite.swift" -o ".build/test-$suite"
    ".build/test-$suite"
done
