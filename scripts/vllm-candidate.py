#!/usr/bin/env python3
"""The GPU run's model servers on another vLLM, for one run by hand (ADR 5,
2026-12-13): deploy/gpu/model-server.yaml with its vllm container on
VLLM_CANDIDATE_IMAGE from images.lock in place of VLLM_IMAGE. The weights
init container keeps the pinned image, so fetch.py runs where it was proved
and only the server changes. gpu.yml's vllm input asks for it; the schedule
never does.

It refuses a manifest whose images are not the pin, one with any image
outside the weights and vllm containers, and a candidate that is not another
vllm-openai x86_64 zstd build pinned by digest. It changes exactly one line.

  python3 -I scripts/vllm-candidate.py <images.lock> <model-server.yaml> <out>
"""
import re
import sys

BUILD = re.compile(r"docker\.io/vllm/vllm-openai:v\d+\.\d+\.\d+-x86_64-zstd@sha256:[0-9a-f]{64}")


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    lock_path, manifest_path, out_path = sys.argv[1:4]
    with open(lock_path) as f:
        lock = dict(re.findall(r"^([A-Z0-9_]+)=(\S+)$", f.read(), re.M))
    pinned, candidate = lock.get("VLLM_IMAGE", ""), lock.get("VLLM_CANDIDATE_IMAGE", "")
    for name, image in (("VLLM_IMAGE", pinned), ("VLLM_CANDIDATE_IMAGE", candidate)):
        if not BUILD.fullmatch(image):
            sys.exit(f"{lock_path}: {name} is not a vllm-openai x86_64 zstd build pinned by digest: {image or 'missing'}")
    if candidate.split("@")[0] == pinned.split("@")[0] or candidate.split("@")[1] == pinned.split("@")[1]:
        sys.exit(f"{lock_path}: VLLM_CANDIDATE_IMAGE is the pin itself")

    with open(manifest_path) as f:
        lines = f.read().split("\n")
    container, seen = None, {}
    for i, line in enumerate(lines):
        m = re.match(r"^\s*- name: (\S+)$", line)
        if m:
            container = m.group(1)
            continue
        m = re.match(r"^(\s+image: )(\S+)$", line)
        if not m:
            continue
        if m.group(2) != pinned:
            sys.exit(f"{manifest_path}:{i + 1}: {m.group(2)} is not images.lock's VLLM_IMAGE")
        if container in seen:
            sys.exit(f"{manifest_path}:{i + 1}: a second image in '{container}'")
        seen[container] = i
    if set(seen) != {"weights", "vllm"}:
        sys.exit(f"{manifest_path}: images in {sorted(seen)}, where only the weights and vllm containers have one each")

    i = seen["vllm"]
    lines[i] = lines[i].replace(pinned, candidate)
    with open(out_path, "w") as f:
        f.write("\n".join(lines))
    print(f"the vllm container on {candidate}; the weights container on {pinned}")


if __name__ == "__main__":
    main()
