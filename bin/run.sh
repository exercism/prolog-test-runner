#!/usr/bin/env bash

# Synopsis:
# Run the test runner on a solution.

# Arguments:
# $1: exercise slug
# $2: absolute path to solution folder
# $3: absolute path to output directory

# Output:
# Writes the test results to a results.json file in the passed-in output directory.
# The test results are formatted according to the specifications at https://github.com/exercism/docs/blob/main/building/tooling/test-runners/interface.md

# Example:
# ./bin/run.sh two-fer /absolute/path/to/two-fer/solution/folder/ /absolute/path/to/output/directory/

# If any required arguments is missing, print the usage and exit
if [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then
    echo "usage: ./bin/run.sh exercise-slug /absolute/path/to/two-fer/solution/folder/ /absolute/path/to/output/directory/"
    exit 1
fi

slug="$1"
input_dir="${2%/}"
output_dir="${3%/}"
exercise="${slug//-/_}"
implementation_file="${input_dir}/${exercise}.pl"
tests_file="${input_dir}/${exercise}_tests.plt"
results_file="${output_dir}/results.json"

# Create the output directory if it doesn't exist
mkdir -p "${output_dir}"

echo "${slug}: testing..."

# Keep --all in argv for the exercise's pending-test helper, while loading
# both source files inside the structured runner.
if ! RUN_IMPLEMENTATION_FILE="${implementation_file}" \
     RUN_TESTS_FILE="${tests_file}" \
     RUN_RESULTS_FILE="${results_file}" \
     swipl -q -s "$(dirname "$0")/runner.pl" -g main -t halt -- --all; then
    jq -n '{version: 2, status: "error", message: "The Prolog runner could not start."}' > "${results_file}"
    exit 1
fi

echo "${slug}: done"
