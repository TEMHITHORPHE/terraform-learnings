#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EC2_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

PGDATABASE="${PGDATABASE:-appdb}"
PGUSER="${PGUSER:-appuser}"
PGPASSWORD="${PGPASSWORD:-localdevpassword}"
POSTGRES_CLIENT_IMAGE="${POSTGRES_CLIENT_IMAGE:-postgres:17-alpine}"

RESET_SCHEMA=0
DUMP_ARG=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [--reset] [path/to/dump.sql[.gz]]

Streams a local .sql or .sql.gz dump into the EC2 PostgreSQL database over TCP.
Uses local psql when installed, or falls back to Docker (${POSTGRES_CLIENT_IMAGE}).

Options:
  --reset     Drop and recreate schema 'public' before importing.
  -h, --help  Show this help message.

Environment overrides:
  PGHOST, PGPORT, PGDATABASE (default: appdb), PGUSER (default: appuser),
  PGPASSWORD (default: localdevpassword), POSTGRES_CLIENT_IMAGE (default: postgres:17-alpine)

If PGHOST/PGPORT are unset, the script reads instance_id from Terraform output
in ${EC2_DIR}, waits for UserData PostgreSQL bootstrap and Floci's socat port
forwarder if still starting, and connects via 127.0.0.1:<socat_port>.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --reset)
      RESET_SCHEMA=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [ -n "${DUMP_ARG}" ]; then
        echo "ERROR: Unexpected extra argument: $1" >&2
        usage >&2
        exit 1
      fi
      DUMP_ARG="$1"
      shift
      ;;
  esac
done

# Resolve SQL dump path (default: ec2/b2b_invoices.sql).
if [ -z "${DUMP_ARG}" ]; then
  SQL_FILE="${EC2_DIR}/b2b_invoices.sql"
elif [ -f "${DUMP_ARG}" ]; then
  SQL_FILE="$(cd "$(dirname "${DUMP_ARG}")" && pwd)/$(basename "${DUMP_ARG}")"
elif [ -f "${EC2_DIR}/${DUMP_ARG}" ]; then
  SQL_FILE="$(cd "$(dirname "${EC2_DIR}/${DUMP_ARG}")" && pwd)/$(basename "${DUMP_ARG}")"
else
  echo "ERROR: SQL dump file not found: ${DUMP_ARG}" >&2
  exit 1
fi

if [ ! -f "${SQL_FILE}" ]; then
  echo "ERROR: SQL dump file not found: ${SQL_FILE}" >&2
  exit 1
fi

run_psql() {
  if command -v psql >/dev/null 2>&1; then
    PGPASSWORD="${PGPASSWORD}" psql -h "${PGHOST}" -p "${PGPORT}" -U "${PGUSER}" -d "${PGDATABASE}" "$@"
  else
    local docker_host="${PGHOST}"
    if [ "${docker_host}" = "127.0.0.1" ] || [ "${docker_host}" = "localhost" ]; then
      docker_host="host.docker.internal"
    fi
    docker run --rm -i -e PGPASSWORD="${PGPASSWORD}" "${POSTGRES_CLIENT_IMAGE}" \
      psql -h "${docker_host}" -p "${PGPORT}" -U "${PGUSER}" -d "${PGDATABASE}" "$@"
  fi
}

# Auto-discover socat host port from Terraform output + Docker if PGHOST/PGPORT aren't set.
INSTANCE_ID=""
EC2_CID=""
if [ -z "${PGHOST:-}" ] || [ -z "${PGPORT:-}" ]; then
  INSTANCE_ID="$(terraform -chdir="${EC2_DIR}" output -raw instance_id)"
  EC2_CID="$(docker ps -qf "label=io.floci.resource-id=${INSTANCE_ID}" | head -n 1 || true)"
  PGHOST="${PGHOST:-127.0.0.1}"

  if [ -z "${PGPORT:-}" ]; then
    FWD_NAME="floci-aws-ec2-fwd-${INSTANCE_ID}-5432"
    echo "Waiting for Floci port forwarder '${FWD_NAME}' ..."
    for attempt in $(seq 1 120); do
      PORT_LINE="$(docker port "${FWD_NAME}" 5432/tcp 2>/dev/null | head -n 1 || true)"
      if [ -n "${PORT_LINE}" ]; then
        PGPORT="${PORT_LINE##*:}"
        break
      fi
      if [ -n "${EC2_CID}" ] && docker exec "${EC2_CID}" test -f /var/log/cloud-init-output.log 2>/dev/null; then
        if docker exec "${EC2_CID}" grep -qE "^ERROR:|command not found" /var/log/cloud-init-output.log 2>/dev/null; then
          echo "ERROR: UserData bootstrap failed inside ${EC2_CID}:" >&2
          docker exec "${EC2_CID}" tail -n 30 /var/log/cloud-init-output.log >&2 || true
          exit 1
        fi
      fi
      if [ $((attempt % 5)) -eq 0 ]; then
        echo "Still waiting for '${FWD_NAME}' ($((attempt * 3))s elapsed) ..."
      fi
      sleep 3
    done
  fi

  if [ -z "${PGPORT:-}" ]; then
    echo "ERROR: Timed out waiting for Floci port forwarder for instance ${INSTANCE_ID}" >&2
    exit 1
  fi
fi

# Wait until PostgreSQL accepts connections as ${PGUSER} to ${PGDATABASE}.
echo "Waiting for PostgreSQL at ${PGHOST}:${PGPORT}/${PGDATABASE} (user: ${PGUSER}) ..."
READY=0
for attempt in $(seq 1 120); do
  if run_psql -tAc "SELECT 1" >/dev/null 2>&1; then
    READY=1
    break
  fi
  if [ -n "${EC2_CID}" ] && docker exec "${EC2_CID}" test -f /var/log/cloud-init-output.log 2>/dev/null; then
    if docker exec "${EC2_CID}" grep -qE "^ERROR:|command not found" /var/log/cloud-init-output.log 2>/dev/null; then
      echo "ERROR: UserData bootstrap failed inside ${EC2_CID}:" >&2
      docker exec "${EC2_CID}" tail -n 30 /var/log/cloud-init-output.log >&2 || true
      exit 1
    fi
  fi
  if [ $((attempt % 5)) -eq 0 ]; then
    echo "Still waiting for PostgreSQL at ${PGHOST}:${PGPORT}/${PGDATABASE} ($((attempt * 3))s elapsed) ..."
  fi
  sleep 3
done

if [ "${READY}" -ne 1 ]; then
  echo "ERROR: Timed out waiting for PostgreSQL at ${PGHOST}:${PGPORT}/${PGDATABASE}" >&2
  exit 1
fi

if [ "${RESET_SCHEMA}" -eq 1 ]; then
  echo "Resetting schema 'public' in '${PGDATABASE}' ..."
  run_psql -v ON_ERROR_STOP=1 -q -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public; GRANT ALL ON SCHEMA public TO CURRENT_USER;"
fi

echo "Importing '${SQL_FILE}' into ${PGHOST}:${PGPORT}/${PGDATABASE} as '${PGUSER}' ..."
case "${SQL_FILE}" in
  *.gz)
    gzip -dc "${SQL_FILE}" | run_psql -v ON_ERROR_STOP=1 -q
    ;;
  *)
    run_psql -v ON_ERROR_STOP=1 -q < "${SQL_FILE}"
    ;;
esac

echo "Done importing '$(basename "${SQL_FILE}")' into '${PGDATABASE}'."
