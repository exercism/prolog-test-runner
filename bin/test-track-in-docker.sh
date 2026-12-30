#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "usage: $0 /path/to/prolog-track [practice-slug]" >&2
}

if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
    usage
    exit 2
fi

if ! track_dir="$(cd -- "$1" && pwd -P)"; then
    echo "track directory not found: $1" >&2
    exit 2
fi
if [[ ! -f "${track_dir}/config.json" || ! -d "${track_dir}/exercises/practice" ]]; then
    echo "expected a Prolog track with config.json and exercises/practice/: ${track_dir}" >&2
    exit 2
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
runner_root="$(cd -- "${script_dir}/.." && pwd)"
slug="${2:-}"

docker build --rm -t exercism/prolog-test-runner "${runner_root}"
docker run \
    --rm \
    --network none \
    --read-only \
    --mount "type=bind,src=${track_dir},dst=/track,readonly" \
    --mount type=tmpfs,dst=/tmp \
    --workdir /opt/test-runner \
    --entrypoint /opt/test-runner/bin/test-track.sh \
    exercism/prolog-test-runner \
    /track \
    "${slug}"
