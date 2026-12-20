#!/bin/bash
# Camera-free association score. Optionally pass an older Sources/Camera.swift.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
# --group scores 3–5 subjects. --turns adds independent head and limb motion.
# --hidden adds face occlusions and timing jitter on separate seeds.
# --swaps reverses detector labels briefly near a crossing.
mode=${1:-}
case "$mode" in --group|--turns|--hidden|--swaps) shift ;; esac
camera=${1:-"$root/Sources/Camera.swift"}
out=$(mktemp -d "${TMPDIR:-/tmp}/mirror-crowd.XXXXXX")
trap 'rm -rf "$out"' EXIT
# Compile only the two association types. No capture framework or device access.
{
    echo 'import Foundation'
    echo 'import simd'
    sed -n '/^struct CrowdPose {/,/^struct CrowdTracker {/p' "$camera"
    sed -n '/^struct CrowdTracker {/,/^}$/ { /^struct CrowdTracker {/!p; }' "$camera"
} > "$out/Association.swift"
if [[ $mode == --group || $mode == --turns || $mode == --hidden || $mode == --swaps ]]; then
    swiftc -O -swift-version 5 "$root/Sources/"{Landmark,Registration}.swift "$out/Association.swift" \
        "$root/Tests/CrowdGroup.swift" -o "$out/check"
    if [[ $# -gt 0 ]]; then
        "$out/check" "$mode"
        exit 0
    fi
    "$out/check" "$mode" --check | tee "$out/score.csv"
    if [[ $mode == --swaps ]]; then
        awk -F, '
            $2==0 && $1=="clean" {
                clean=1
                if ($3!=108 || $7 || $12) exit 1
            }
            $2==0 && $1=="total" {
                total=1
                if ($3!=1080 || $5<430000 || $7>3500 || $9>50 || $10 ||
                    $12>650 || $14>45 || $17>90 || $18>18) exit 1
            }
            END {if (!total || !clean) exit 1}
        ' "$out/score.csv"
        exit 0
    fi
    awk -F, -v moving="$mode" '
        BEGIN {turns=(moving=="--turns"); hidden=(moving=="--hidden")}
        $2==0 && $1=="clean" {clean=1; if ($7 || $12) exit 1}
        $2==0 && $1=="blind" {
            blind=1
            if ($3!=108 || $9 || $10 || $7>1000 || $14>(hidden?35:20)) exit 1
        }
        $2==0 && $1=="total" {
            total=1
            if ($3!=1080 || $5<(hidden?425000:430000) || $9 || $10 || $7/$5>(hidden?0.012:turns?0.010:0.007) ||
                $12/$11>(hidden?0.004:0.003) || $14>(hidden?70:45) ||
                $17>(hidden?120:turns?90:80) ||
                $18>(hidden?14:8) || $19>2200) exit 1
        }
        END {if (!total || !clean || !blind) exit 1}
    ' "$out/score.csv"
    exit 0
fi
swiftc -O -swift-version 5 "$root/Sources/"{Landmark,Registration}.swift "$out/Association.swift" \
    "$root/Tests/CrowdCrossing.swift" -o "$out/check"
"$out/check" | tee "$out/score.csv"
if [[ $# -eq 0 ]]; then
    # A visible person must stay drawn, with no ID fragmentation or
    # sustained transfers. Keep comparison mode usable on the old code.
    awk -F, '
        $2=="total" && ($1=="basic" || $1=="separated") && ($5 || $10) {exit 1}
        $1=="all" {
            total=1
            if ($3<1792 || $4<400000 || $5/$4>0.0001 || $6 || $8 ||
                $10/$9>0.0001 || $12 || $13>100) exit 1
        }
        END {if (!total) exit 1}
    ' "$out/score.csv"
fi
