#!/bin/bash
# Run on the Apple Paravirtual GPU guest after bash ./build.sh.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
logs=$(mktemp -d "$PWD/build/validation.XXXXXX")
lib="$PWD/build/libapple7fix.dylib"
clean=(env -u DYLD_INSERT_LIBRARIES -u AP7_MAX_FAMILY -u AP7_METAL3
       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH
       -u AP7_LOD -u AP7_X86_INFO_HOST AP7_LOG="$logs/patch.log")
run() {
  local name=$1
  shift
  if "${clean[@]}" "$@" > "$logs/$name.log" 2>&1; then
    echo "PASS $name"
  else
    local rc=$?
    cat "$logs/$name.log" >&2
    echo "FAIL $name exit=$rc logs=$logs" >&2
    exit "$rc"
  fi
}
families() {
  local name=$1 cap=$2 metal3=$3
  awk -v cap="$cap" -v metal3="$metal3" '
    /^supportsFamily / {
      family=$3; gsub(/[^0-9]/,"",family); family+=0
      host=$5; sub(/^host=/,"",host)
      expected="no"
      if ((family>=1001 && family<=cap) || (family==5001 && metal3)) expected=host
      if ($4!=expected) {print "Wrong family response:", $0, "expected=" expected; bad=1}
      count++
    }
    END {if (count!=13 || bad) exit 1}
  ' "$logs/$name.log"
}

run regression ./build/patch_regression
run regression-lod ./build/patch_regression --lod
run regression-lod-owned ./build/patch_regression --lod-owned
run baseline-compute ./build/apple7test
if ! grep -q 'class=AppleParavirtDevice' "$logs/baseline-compute.log"; then
  echo 'This integration matrix requires AppleParavirtDevice.' >&2
  exit 1
fi
for test in metal3render_test family_array_probe gpu_stress; do
  run "baseline-$test" "./build/$test"
done

run baseline-lod-caps ./build/d3dmetal_probe caps
baseline_lod=$(sed -n 's/^supportsQueryTextureLOD=//p' "$logs/baseline-lod-caps.log")
[[ $baseline_lod == 0 || $baseline_lod == 1 ]]
run baseline-lod-query ./build/capability_exec_probe lod-query
run baseline-icb ./build/capability_exec_probe icb
for mode in lod-off lod-on lod-experimental; do
  options=("DYLD_INSERT_LIBRARIES=$lib")
  expected=$baseline_lod
  case "$mode" in
    lod-off) options+=(AP7_LOD=0) ;;
    lod-on) options+=(AP7_LOD=1); expected=1 ;;
    lod-experimental) options+=(AP7_LOD=1 AP7_MAX_FAMILY=1009 AP7_METAL3=1); expected=1 ;;
  esac
  run "$mode-caps" "${options[@]}" ./build/d3dmetal_probe caps
  grep -qx "supportsQueryTextureLOD=$expected" "$logs/$mode-caps.log"
  run "$mode-query" "${options[@]}" ./build/capability_exec_probe lod-query
  run "$mode-icb" "${options[@]}" ./build/capability_exec_probe icb
done

for mode in safe cap7 experimental cap11 invalid zero-flags; do
  options=("DYLD_INSERT_LIBRARIES=$lib")
  cap=1005 metal3=0
  case "$mode" in
    cap7) options+=(AP7_MAX_FAMILY=1007); cap=1007 ;;
    experimental) options+=(AP7_MAX_FAMILY=1009 AP7_METAL3=1 AP7_FAMILYNAME=1); cap=1009; metal3=1 ;;
    cap11) options+=(AP7_MAX_FAMILY=1011); cap=1011 ;;
    invalid) options+=(AP7_MAX_FAMILY=1009garbage) ;;
    zero-flags) options+=(AP7_METAL3=0 AP7_FAMILYNAME=0) ;;
  esac
  run "$mode-compute" "${options[@]}" ./build/apple7test
  families "$mode-compute" "$cap" "$metal3"
  run "$mode-array" "${options[@]}" ./build/family_array_probe
  if [[ $mode == safe || $mode == experimental ]]; then
    for test in metal3render_test gpu_stress; do
      run "$mode-$test" "${options[@]}" "./build/$test"
    done
  fi
done

# Catch install/startup timing regressions across fresh processes.
for ((i=1; i<=10; i++)); do
  run "startup-$i" "DYLD_INSERT_LIBRARIES=$lib" ./build/apple7test
  families "startup-$i" 1005 0
done
echo "Validation passed. Evidence: $logs"
