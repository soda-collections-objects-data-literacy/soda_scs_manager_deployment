#!/usr/bin/env bash
# Runs the kernel tests of the SCS Manager module in parallel against a
# throwaway MariaDB whose data lives in RAM (tmpfs). Dev only, never on Prime.
#
# Why: a kernel test installs its own schema for every test case. On the
# shared MariaDB every CREATE/DROP TABLE goes to disk (about 0.1 s each), so a
# single test case takes about 20 s and the suite hours. In RAM the same case
# takes under a second. The tests also no longer create tables in the database
# all services share.
#
# The test database is started for this run and removed at the end, also on
# Ctrl-C; its password is random and exists only during the run. Large classes
# are split by test method into several phpunit processes, so one big class
# does not run alone at the end.
#
# Usage:
#   bash 01_scripts/scs-manager-stack/run-kernel-tests.bash [-j JOBS] [PATH]
#     -j JOBS  phpunit processes at once (default 3; each needs about 300 MB)
#     PATH     test directory or file relative to web/
#              (default: modules/contrib/soda_scs_manager/tests/src/Kernel)
#
# Logs: one file per chunk in ${SCS_KERNEL_TEST_LOG_DIR:-/tmp/scs-kernel-tests}.
# Exit code 0 when every chunk passed.

set -euo pipefail

readonly DEFAULT_TEST_PATH="modules/contrib/soda_scs_manager/tests/src/Kernel"
readonly TEST_DB_IMAGE="mariadb:11.8"
readonly TEST_DB_MEMORY="768m"
readonly TEST_DB_TMPFS_SIZE="1g"
# A class with more test cases than this is split into chunks of about this size.
readonly MAX_CASES_PER_CHUNK=25
readonly CHUNK_TIMEOUT_SECONDS=900

jobs=3
while getopts "j:h" opt; do
  case "${opt}" in
    j) jobs="${OPTARG}" ;;
    *) sed -n '2,23p' "$0"; exit 2 ;;
  esac
done
shift $((OPTIND - 1))
test_path="${1:-${DEFAULT_TEST_PATH}}"
[[ "${jobs}" =~ ^[1-9][0-9]*$ ]] || { echo "Error: -j needs a positive number." >&2; exit 2; }

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../global/scs-container-names.bash"
scs_load_container_names

manager="${SCS_CONTAINER_MANAGER}"
test_db="${SCS_CONTAINER_KERNELTEST_DB:-manager--kerneltest--db}"
log_dir="${SCS_KERNEL_TEST_LOG_DIR:-/tmp/scs-kernel-tests}"

docker inspect "${manager}" >/dev/null 2>&1 || { echo "Error: container ${manager} is not running." >&2; exit 1; }

# The test database joins the network the manager shares with its Redis, the
# stack's internal network; no other container is touched.
network="${SCS_KERNEL_TEST_NETWORK:-}"
if [[ -z "${network}" ]]; then
  network="$(comm -12 \
    <(docker inspect "${manager}" --format '{{range $k, $v := .NetworkSettings.Networks}}{{println $k}}{{end}}' | sort) \
    <(docker inspect "${SCS_CONTAINER_MANAGER_REDIS}" --format '{{range $k, $v := .NetworkSettings.Networks}}{{println $k}}{{end}}' 2>/dev/null | sort) \
    | sed '/^$/d' | head -n 1)"
fi
[[ -n "${network}" ]] || { echo "Error: no network found; set SCS_KERNEL_TEST_NETWORK." >&2; exit 1; }

if docker inspect "${test_db}" >/dev/null 2>&1; then
  echo "Error: ${test_db} exists already (another run?). Remove it with: docker rm -f ${test_db}" >&2
  exit 1
fi

cleanup() { docker rm -f "${test_db}" >/dev/null 2>&1 || true; }
trap cleanup EXIT
trap 'exit 130' INT TERM

db_password="$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
# Durability is switched off on purpose: the data is thrown away after the run.
docker run -d --name "${test_db}" --network "${network}" --memory "${TEST_DB_MEMORY}" \
  --tmpfs "/var/lib/mysql:rw,size=${TEST_DB_TMPFS_SIZE}" \
  -e MARIADB_RANDOM_ROOT_PASSWORD=1 -e MARIADB_DATABASE=kerneltest \
  -e MARIADB_USER=kerneltest -e MARIADB_PASSWORD="${db_password}" \
  "${TEST_DB_IMAGE}" \
  --innodb-buffer-pool-size=128M --innodb-flush-log-at-trx-commit=0 \
  --innodb-doublewrite=0 --skip-log-bin --max-connections=100 >/dev/null

for _ in $(seq 1 60); do
  docker exec "${test_db}" healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1 && break
  sleep 1
done
docker exec "${test_db}" healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1 \
  || { echo "Error: ${test_db} did not become ready." >&2; docker logs --tail 20 "${test_db}" >&2; exit 1; }

export SIMPLETEST_DB="mysql://kerneltest:${db_password}@${test_db}:3306/kerneltest"

rm -rf "${log_dir}"
mkdir -p "${log_dir}"

# One line per test case: "Class::method". Data-provider cases repeat the method.
docker exec -w /opt/drupal/web "${manager}" ../vendor/bin/phpunit -c core --list-tests "${test_path}" 2>/dev/null \
  | sed -n 's/^ - \([^:]*\)::\([A-Za-z0-9_]*\).*/\1 \2/p' > "${log_dir}/cases.txt"
[[ -s "${log_dir}/cases.txt" ]] || { echo "Error: no tests found under ${test_path}." >&2; exit 1; }

# Chunks: "<file> <filter or ->", one class per chunk, big classes split by method.
docker exec -w /opt/drupal/web "${manager}" sh -c 'find "$1" -name "*Test.php"' sh "${test_path}" > "${log_dir}/files.txt" \
  || echo "${test_path}" > "${log_dir}/files.txt"
awk -v max="${MAX_CASES_PER_CHUNK}" '
  NR == FNR { n = split($0, p, "/"); file[substr(p[n], 1, length(p[n]) - 4)] = $0; next }
  {
    cls = $1; sub(/.*\\/, "", cls)
    if (!(cls in total)) order[++classes] = cls
    total[cls]++
    if (!((cls, $2) in seen)) { seen[cls, $2] = 1; methods[cls] = methods[cls] " " $2; count[cls, $2] = 0 }
    count[cls, $2]++
  }
  END {
    for (i = 1; i <= classes; i++) {
      cls = order[i]
      if (!(cls in file)) continue
      if (total[cls] <= max) { print file[cls], "-"; continue }
      m = split(substr(methods[cls], 2), list, " ")
      filter = ""; size = 0
      for (j = 1; j <= m; j++) {
        filter = filter (filter == "" ? "" : "|") list[j]; size += count[cls, list[j]]
        if (size >= max || j == m) { print file[cls], "/::(" filter ")([^A-Za-z0-9_]|$)/"; filter = ""; size = 0 }
      }
    }
  }' "${log_dir}/files.txt" "${log_dir}/cases.txt" > "${log_dir}/chunks.txt"

run_chunk() {
  local file="$1" filter="$2" index="$3" name started rc
  name="$(basename "${file}" .php)-${index}"
  started="$(date +%s)"
  local args=(-c core "${file}")
  [[ "${filter}" == "-" ]] || args+=(--filter "${filter}")
  rc=0
  timeout "${CHUNK_TIMEOUT_SECONDS}" docker exec -w /opt/drupal/web -e XDEBUG_MODE=off -e SIMPLETEST_DB \
    "${manager}" ../vendor/bin/phpunit "${args[@]}" > "${log_dir}/${name}.log" 2>&1 || rc=$?
  echo "${rc} $(( $(date +%s) - started ))s ${name}" >> "${log_dir}/summary.txt"
  [[ "${rc}" -eq 0 ]] && echo "ok     ${name}" || echo "FAILED ${name} (exit ${rc}, ${log_dir}/${name}.log)"
}
export -f run_chunk
export manager log_dir CHUNK_TIMEOUT_SECONDS

total_cases="$(wc -l < "${log_dir}/cases.txt")"
echo "Running ${total_cases} test cases in $(wc -l < "${log_dir}/chunks.txt") chunks, ${jobs} at a time (test database ${test_db} on ${network})."
started="$(date +%s)"
awk '{ print $1, $2, NR }' "${log_dir}/chunks.txt" \
  | xargs -P "${jobs}" -L 1 bash -c 'run_chunk "$@"' _ || true

failed="$(awk '$1 != 0' "${log_dir}/summary.txt" | wc -l)"
echo "Done in $(( $(date +%s) - started )) s: ${total_cases} test cases, ${failed} failed chunk(s). Logs: ${log_dir}"
[[ "${failed}" -eq 0 ]]
