#!/usr/bin/env bash
# Does the GPU run's vllm input change the server and nothing else (ADR 5,
# 2026-12-13)? scripts/vllm-candidate.py must write deploy/gpu/model-server.yaml
# with one line changed, the vllm container's image, to images.lock's
# VLLM_CANDIDATE_IMAGE, the weights container still on VLLM_IMAGE; and refuse a
# candidate that is the pin, and a manifest with an image it does not know.
# A run by hand that measures the pin while it says the candidate, or moves
# fetch.py to the new image, is the break tests/vllm-candidate-plants.tsv plants.
#
#   tests/vllm-candidate.sh     (no cluster, no account: run in CI's lint job)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/vllm-candidate.XXXXXX")"; trap 'rm -rf "$work"' EXIT
script="$ROOT/scripts/vllm-candidate.py"
lock="$ROOT/images.lock"
manifest="$ROOT/deploy/gpu/model-server.yaml"
pinned="$(sed -n 's/^VLLM_IMAGE=//p' "$lock")"
candidate="$(sed -n 's/^VLLM_CANDIDATE_IMAGE=//p' "$lock")"
fail=0
ok() { echo "OK: $*"; }
bad() { echo "FAIL: $*"; fail=1; }

# The line of each container's image, found here without the script's parser.
image_line() { awk -v c="$1" '/^[[:space:]]*- name: /{n=$3} /^[[:space:]]+image: /{if (n == c) print NR}' "$2"; }

if python3 -I "$script" "$lock" "$manifest" "$work/out.yaml" >/dev/null; then
  changed="$(diff "$manifest" "$work/out.yaml" | grep -c '^>' || true)"
  if [ "$changed" = 1 ]; then ok "one line changed"; else bad "$changed lines changed, not one"; fi
  v="$(image_line vllm "$work/out.yaml")"; w="$(image_line weights "$work/out.yaml")"
  if [ -n "$v" ] && [ "$(sed -n "${v}p" "$work/out.yaml" | awk '{print $2}')" = "$candidate" ]; then
    ok "the vllm container runs the candidate"
  else
    bad "the vllm container does not run $candidate"
  fi
  if [ -n "$w" ] && [ "$(sed -n "${w}p" "$work/out.yaml" | awk '{print $2}')" = "$pinned" ]; then
    ok "the weights container keeps the pin"
  else
    bad "the weights container left $pinned"
  fi
else
  bad "the candidate manifest was refused"
fi

# A candidate that is the pin would measure the pin under the candidate's name.
sed "s|^VLLM_CANDIDATE_IMAGE=.*|VLLM_CANDIDATE_IMAGE=$pinned|" "$lock" > "$work/same.lock"
if python3 -I "$script" "$work/same.lock" "$manifest" "$work/x.yaml" >/dev/null 2>&1; then
  bad "a candidate that is the pin is accepted"
else
  ok "a candidate that is the pin is refused"
fi

# A third container on the pinned image: the script would leave it on the pin,
# so the run would serve from two vLLMs while it named one.
awk -v img="$pinned" '{print} /^          image: .*vllm-openai/ && !done {print "        - name: extra"; print "          image: " img; done=1}' \
  "$manifest" > "$work/extra.yaml"
[ "$(grep -c 'name: extra$' "$work/extra.yaml")" = 1 ] || bad "the extra container was not added to the copy"
if python3 -I "$script" "$lock" "$work/extra.yaml" "$work/x.yaml" >/dev/null 2>&1; then
  bad "a manifest with an image outside weights and vllm is accepted"
else
  ok "a manifest with an image outside weights and vllm is refused"
fi

[ "$fail" -eq 0 ] || { echo "The GPU run's vllm input could run something else than it says." >&2; exit 1; }
echo "The GPU run's vllm input changes the vllm container's image, and only that."
