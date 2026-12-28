#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scratch="${TMPBUILD:-$(getconf DARWIN_USER_CACHE_DIR)/org.pagespace.editor}/debug"
work="$(mktemp -d "${TMPDIR:-/tmp}/PageSpaceTests.XXXXXXXX")"
swift test --scratch-path "$scratch"
swift build --scratch-path "$scratch"
"$(swift build --show-bin-path --scratch-path "$scratch")/PageSpace" --verify "$work"
printf '样书测试输出  %s\n' "$work"
