#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "usage: $0 /path/to/prolog-track [practice-slug]" >&2
}

if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
    usage
    exit 2
fi

track_dir="${1%/}"
requested_slug="${2:-}"
practice_dir="${track_dir}/exercises/practice"
runner_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ ! -f "${track_dir}/config.json" || ! -d "${practice_dir}" ]]; then
    echo "expected a Prolog track with config.json and exercises/practice/: ${track_dir}" >&2
    exit 2
fi

read_single_path() {
    local config_file="$1"
    local key="$2"

    jq -er --arg key "${key}" '
        .files[$key] as $paths
        | if ($paths | type) == "array"
             and ($paths | length) == 1
             and ($paths[0] | type) == "string"
          then $paths[0]
          else error("files." + $key + " must contain exactly one path")
          end
    ' "${config_file}"
}

if [[ -n "${requested_slug}" ]]; then
    if [[ ! -d "${practice_dir}/${requested_slug}" ]]; then
        echo "practice exercise not found: ${requested_slug}" >&2
        exit 2
    fi
    slugs=("${requested_slug}")
else
    mapfile -t slugs < <(find "${practice_dir}" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
fi

if [[ "${#slugs[@]}" -eq 0 ]]; then
    echo "no practice exercises found under ${practice_dir}" >&2
    exit 2
fi

work_dir="$(mktemp -d /tmp/prolog-practice-sweep.XXXXXX)"
trap 'rm -rf "${work_dir}"' EXIT
input_dir="${work_dir}/input"
output_dir="${work_dir}/output"
passed=0
failed=0

echo "Running ${#slugs[@]} practice exercise(s) with canonical examples..."

for slug in "${slugs[@]}"; do
    exercise_dir="${practice_dir}/${slug}"
    config_file="${exercise_dir}/.meta/config.json"
    snake_slug="${slug//-/_}"

    if [[ ! -f "${config_file}" ]]; then
        echo "${slug}: missing .meta/config.json" >&2
        failed=$((failed + 1))
        continue
    fi

    if ! solution_path="$(read_single_path "${config_file}" solution)"; then
        echo "${slug}: invalid files.solution in .meta/config.json" >&2
        failed=$((failed + 1))
        continue
    fi
    if ! test_path="$(read_single_path "${config_file}" test)"; then
        echo "${slug}: invalid files.test in .meta/config.json" >&2
        failed=$((failed + 1))
        continue
    fi
    if ! example_path="$(read_single_path "${config_file}" example)"; then
        echo "${slug}: invalid files.example in .meta/config.json" >&2
        failed=$((failed + 1))
        continue
    fi

    expected_solution="${snake_slug}.pl"
    expected_tests="${snake_slug}_tests.plt"
    if [[ "${solution_path}" != "${expected_solution}" || "${test_path}" != "${expected_tests}" ]]; then
        echo "${slug}: configured solution/test paths do not match the native runner's expected names" >&2
        echo "  solution: ${solution_path}; expected: ${expected_solution}" >&2
        echo "  tests: ${test_path}; expected: ${expected_tests}" >&2
        failed=$((failed + 1))
        continue
    fi

    if [[ ! -f "${exercise_dir}/${solution_path}" || ! -f "${exercise_dir}/${test_path}" || ! -f "${exercise_dir}/${example_path}" ]]; then
        echo "${slug}: missing configured solution, test, or canonical example file" >&2
        failed=$((failed + 1))
        continue
    fi

    rm -rf "${input_dir}" "${output_dir}"
    mkdir -p "${input_dir}"
    if ! cp -R "${exercise_dir}/." "${input_dir}/" || ! cp "${exercise_dir}/${example_path}" "${input_dir}/${solution_path}"; then
        echo "${slug}: could not stage canonical example and exercise files" >&2
        failed=$((failed + 1))
        continue
    fi

    runner_exit=0
    timeout 20s "${runner_dir}/bin/run.sh" "${slug}" "${input_dir}" "${output_dir}" || runner_exit=$?
    results_file="${output_dir}/results.json"
    if [[ ! -f "${results_file}" ]]; then
        echo "${slug}: runner did not write results.json (exit ${runner_exit})" >&2
        failed=$((failed + 1))
        continue
    fi
    if ! jq -e '
        .version == 2
        and (.status == "pass" or .status == "fail" or .status == "error")
        and (if .status == "pass" or .status == "fail" then (.tests | type) == "array" else true end)
    ' "${results_file}" >/dev/null; then
        echo "${slug}: runner produced invalid v2 results.json" >&2
        failed=$((failed + 1))
        continue
    fi

    status="$(jq -r '.status' "${results_file}")"
    test_count="$(jq -r '(.tests // []) | length' "${results_file}")"
    tests_passed="$(jq -r '(.tests // []) | all(.[]; .status == "pass")' "${results_file}")"
    if [[ "${runner_exit}" -eq 0 && "${status}" == "pass" && "${test_count}" -gt 0 && "${tests_passed}" == "true" ]]; then
        echo "${slug}: pass (${test_count} tests)"
        passed=$((passed + 1))
        continue
    fi

    echo "${slug}: ${status} (${test_count} tests; runner exit ${runner_exit})" >&2
    jq -r '
        if .status == "error" then
            "  " + (.message // "No runner error message")
        else
            (.tests // [])
            | map(select(.status != "pass"))
            | .[]
            | "  " + .name + " [" + .status + "]: " + (.message // "No test message")
        end
    ' "${results_file}" >&2
    failed=$((failed + 1))
done

echo "Practice sweep: ${passed} passed, ${failed} failed, ${#slugs[@]} total"
if [[ "${failed}" -gt 0 ]]; then
    exit 1
fi
