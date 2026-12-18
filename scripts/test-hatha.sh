#!/bin/bash
# Full synthetic matrix or a trace for one named case. No live video.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/tests}"
seed="${2:-21}"
case_name="${3:-}"
if [[ ! "$seed" =~ ^[0-9]+$ || ! "$case_name" =~ ^[a-z0-9-]*(-lead-[0-9]+\.[0-9]+)?$ ]]; then
    echo "usage: $0 [output [unsigned-seed [trial-name]]]" >&2
    exit 2
fi
for input in Sources/*.swift Tests/*.swift scripts/test-render.sh; do
    if [[ ! -x "$out/check" || "$input" -nt "$out/check" ]]; then
        MIRROR_BUILD_ONLY=1 ./scripts/test-render.sh build/tests/fixtures "$out"
        break
    fi
done
export NSUnbufferedIO=YES
dir="$out/hatha-$seed"
if [[ -n "${MIRROR_HATHA_NOISE_SEED+x}" ]]; then
    [[ "$MIRROR_HATHA_NOISE_SEED" =~ ^[0-9]+$ ]] || { echo "Invalid noise seed" >&2; exit 2; }
    dir="$dir-noise-$MIRROR_HATHA_NOISE_SEED"
fi
if [[ -n "$case_name" ]]; then
    mkdir -p "$dir/$case_name"
    exec "$out/check" --hatha "$dir/$case_name" 0 1 "$seed" "$case_name"
fi
mkdir -p "$dir"
pids=()
for shard in {0..5}; do
    "$out/check" --hatha "$dir" "$shard" 6 "$seed" >"$dir/$shard.log" 2>&1 &
    pids+=("$!")
done
failed=0
for pid in "${pids[@]}"; do
    wait "$pid" || failed=1
done
if (( failed )); then
    echo "Hatha worker failed. Check $dir/*.log" >&2
    exit 1
fi
awk 'FNR==1 && NR!=1 {next} {print}' "$dir"/part-{0..5}.csv > "$dir/summary.csv"
awk -F, '
NR==1 {width=NF}
NR>1 {
    if (seen[$1]++ || NF!=width) invalid=1
    frames+=$2
    detached+=$5
    group=/-field,/ ? "field" : /-stress,/ ? "stress" : (/^mac-/ ? "device" : "reference")
    n[group]++
    score[group]+=$8
    if (!$2) { rejected++; print "Rejected scan", $1, $NF }
    if ($(NF-3)=="true") fitted[group]++
    if ($(NF-2)=="true") linked[group]++
    if ($(NF-1)=="true") reference[group]++
}
END {
    for (g in n) printf "%s: %d cases, %d fitted, %d linked, %d hip references, %.2f%% mean within 100 mm\n", g,n[g],fitted[g],linked[g],reference[g],100*score[g]/n[g]
    printf "%d trials, %d frames, %d rejected, %d detached\n",NR-1,frames,rejected,detached
    if (invalid || NR!=139 || n["device"]!=36 || n["field"]!=36 || n["stress"]!=36 || detached) exit 1
    if (score["device"]<0.92*n["device"] || linked["device"]!=n["device"]) exit 1
}' "$dir/summary.csv"
