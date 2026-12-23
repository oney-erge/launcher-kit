#!/usr/bin/env bash
# Checks the shell helpers. Run with: bash tests/test-install-utils.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=template/scripts/install-utils.sh
source template/scripts/install-utils.sh

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
printf '%s\n' '[dependency-groups]' 'dev = ["pytest"]' 'cu130 = ["torch"]' 'cu126 = ["torch"]' \
  '[tool.uv.sources]' 'torch = [{ index = "pytorch-cu132", group = "cu132" }]' >"$scratch/pyproject.toml"

expect() {
  local got
  got=$(install_cuda_group "$scratch" "$1")
  [ "$got" = "$2" ] || { echo "FAILED: driver CUDA '$1' selected '$got', expected '$2'" >&2; exit 1; }
  echo "ok: driver CUDA '$1' selects '$2'"
}
expect 13.2 cu130
expect 13.0 cu130
expect 12.9 cu126
expect 12.6 cu126
expect 12.4 ""
expect "" ""

expect_driver() {
  local got header=$1
  nvidia-smi() { echo "$header"; }
  got=$(install_driver_cuda)
  [ "$got" = "$2" ] || { echo "FAILED: '$header' was read as '$got', expected '$2'" >&2; exit 1; }
  echo "ok: '$header' is read as '$2'"
}
expect_driver "| Driver Version: 595.10   CUDA Version: 13.2     |" 13.2
expect_driver "| KMD Version: 621.01   CUDA UMD Version: 13.5     |" 13.5
expect_driver "NVIDIA-SMI has failed" ""
echo "All shell helper checks passed."
