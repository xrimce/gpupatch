#!/bin/bash
# Standalone Metal samples only. Does not install or run CrossOver/D3DMetal.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
logs=$(mktemp -d "$PWD/build/d3dmetal.XXXXXX")
clean=(env -u DYLD_INSERT_LIBRARIES -u AP7_MAX_FAMILY -u AP7_METAL3
       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH
       -u AP7_LOD -u AP7_X86_INFO_HOST)
architectures=(arm64)
if /usr/sbin/pkgutil --pkg-info com.apple.pkg.RosettaUpdateAuto >/dev/null 2>&1; then
  architectures+=(x86_64)
fi
printf 'architecture\tmode\tcase\tstatus\texit\n' > "$logs/results.tsv"
for architecture in "${architectures[@]}"; do
  if [[ $architecture == x86_64 ]]; then
    "${clean[@]}" ./build/patch_regression-x86_64 > "$logs/x86_64-regression.log" 2>&1
    cat "$logs/x86_64-regression.log"
    "${clean[@]}" ./build/patch_regression-x86_64 --lod > "$logs/x86_64-regression-lod.log" 2>&1
    "${clean[@]}" ./build/patch_regression-x86_64 --lod-owned > "$logs/x86_64-regression-lod-owned.log" 2>&1
  fi
  modes=(baseline safe experimental lod-off lod-on lod-experimental)
  if [[ $architecture == x86_64 ]]; then modes+=(x86-info-off x86-info-on); fi
  baseline_lod=
  for mode in "${modes[@]}"; do
    binary=./build/d3dmetal_probe
    if [[ $architecture == x86_64 ]]; then binary=./build/d3dmetal_probe-x86_64; fi
    options=("AP7_LOG=$logs/$architecture-$mode-patch.log")
    if [[ $mode != baseline ]]; then
      options+=("DYLD_INSERT_LIBRARIES=$PWD/build/libapple7fix.dylib")
    fi
    if [[ $mode == experimental ]]; then
      options+=(AP7_MAX_FAMILY=1009 AP7_METAL3=1)
    fi
    case "$mode" in
      lod-off) options+=(AP7_LOD=0) ;;
      lod-on) options+=(AP7_LOD=1) ;;
      lod-experimental) options+=(AP7_LOD=1 AP7_MAX_FAMILY=1009 AP7_METAL3=1) ;;
      x86-info-off) options+=(AP7_X86_INFO_HOST=0 AP7_MAX_FAMILY=1009 AP7_METAL3=1) ;;
      x86-info-on) options+=(AP7_X86_INFO_HOST=1 AP7_MAX_FAMILY=1009 AP7_METAL3=1 AP7_LOD=1) ;;
    esac
    for sample in caps arguments addresses wave rwtexture bc lod-query icb; do
      sample_binary=$binary
      if [[ $sample == lod-query || $sample == icb ]]; then
        sample_binary=./build/capability_exec_probe
        if [[ $architecture == x86_64 ]]; then sample_binary=./build/capability_exec_probe-x86_64; fi
      fi
      rc=0
      "${clean[@]}" "${options[@]}" "$sample_binary" "$sample" \
        > "$logs/$architecture-$mode-$sample.log" 2>&1 || rc=$?
      if [[ $rc == 77 && ( $sample == lod-query || $sample == icb ) ]]; then
        cat "$logs/$architecture-$mode-$sample.log" >&2
        echo "FAIL required partial-capability execution skipped: $architecture $mode $sample" >&2
        exit 77
      fi
      case "$rc" in
        0) status=PASS ;;
        77) status=SKIP ;;
        *)
          cat "$logs/$architecture-$mode-$sample.log" >&2
          echo "FAIL $architecture $mode $sample exit=$rc logs=$logs" >&2
          exit "$rc"
          ;;
      esac
      printf '%s\t%s\t%s\t%s\t%s\n' "$architecture" "$mode" "$sample" "$status" "$rc" >> "$logs/results.tsv"
      echo "$status $architecture $mode $sample"
    done
    grep -q "^architecture=$architecture$" "$logs/$architecture-$mode-caps.log"
    if [[ $mode == baseline ]]; then
      baseline_lod=$(sed -n 's/^supportsQueryTextureLOD=//p' "$logs/$architecture-$mode-caps.log")
      [[ $baseline_lod == 0 || $baseline_lod == 1 ]]
    fi
    expected_lod=$baseline_lod
    if [[ $mode == lod-on || $mode == lod-experimental || $mode == x86-info-on ]]; then expected_lod=1; fi
    grep -qx "supportsQueryTextureLOD=$expected_lod" "$logs/$architecture-$mode-caps.log"
    if [[ $mode != baseline ]]; then
      test -s "$logs/$architecture-$mode-patch.log"
      if [[ $architecture == arm64 ]]; then
        grep -q 'installed supportsFamily patch' "$logs/$architecture-$mode-patch.log"
      fi
    fi
    if [[ $architecture == x86_64 && $mode != baseline ]]; then
      # The opt-in fallback reads a validated snapshot; it adds no host selector.
      if [[ $mode == x86-info-on ]]; then
        grep -q 'hostSupportsFamily: ABI=MISSING' "$logs/$architecture-$mode-caps.log"
        grep -q 'Apple5=1 Apple7=1 Apple9=1 Metal3=0 Metal4=0' "$logs/$architecture-$mode-caps.log"
        grep -q 'x86 deviceInfo validated build=26C91 .*extent=236 mask=63 clamped=1009 .*Metal3 remains NO' "$logs/$architecture-$mode-patch.log"
        grep -q 'installed supportsFamily patch' "$logs/$architecture-$mode-patch.log"
        grep -q 'installed supportsQueryTextureLOD patch AP7_LOD=1' "$logs/$architecture-$mode-patch.log"
      elif grep -q 'hostSupportsFamily: ABI=MISSING' "$logs/$architecture-$mode-caps.log"; then
        grep -q 'Apple5=1 Apple7=0 Apple9=0 Metal3=0 Metal4=0' "$logs/$architecture-$mode-caps.log"
        grep -q 'missing hostSupportsFamily/supportsFamily; not installing' "$logs/$architecture-$mode-patch.log"
      fi
    fi
  done
done
echo "Metal prerequisite samples completed. This does NOT establish D3DMetal/game compatibility."
echo "Evidence: $logs"
