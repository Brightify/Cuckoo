#!/usr/bin/env bash
# Points the plugins at a prebuilt generator `artifactbundle` instead of the source build,
# by setting `prebuiltGenerator` in both manifests, Package.swift and Package@swift-6.2.swift.
#
#   scripts/set-prebuilt-generator.sh remote <url> <checksum>   the release commit: the bundle attached to a release
#   scripts/set-prebuilt-generator.sh local <path>              a bundle inside the package, to test it
set -euo pipefail

cd "$(dirname "$0")/.."

case "${1:-}" in
    remote) [[ $# -eq 3 ]] || { echo "usage: $0 remote <url> <checksum>" >&2; exit 2; }
        value=".remote(url: \"$2\", checksum: \"$3\")" ;;
    local) [[ $# -eq 2 ]] || { echo "usage: $0 local <path>" >&2; exit 2; }
        value=".local(path: \"$2\")" ;;
    *) echo "usage: $0 remote <url> <checksum> | local <path>" >&2; exit 2 ;;
esac

line='let prebuiltGenerator: GeneratorBinary? = nil'
replacement="let prebuiltGenerator: GeneratorBinary? = $value"
# Package.swift is Swift 6.0's manifest, Package@swift-6.2.swift the one for 6.2 and later.
for manifest in Package.swift Package@swift-6.2.swift; do
    if [[ "$(grep -cxF "$line" "$manifest")" -ne 1 ]]; then
        echo "$manifest doesn't have exactly one line: $line" >&2
        exit 1
    fi
    awk -v line="$line" -v replacement="$replacement" '$0 == line { print replacement; next } { print }' "$manifest" > "$manifest.new"
    mv "$manifest.new" "$manifest"
    echo "$manifest: $replacement"
done
