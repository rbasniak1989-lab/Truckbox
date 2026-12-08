#!/bin/sh
# Execute com pgserver==0.1.4 e psycopg[binary]==3.3.3 em um venv local.
set -eu
case "${1:-load}" in
    load|queries|outage|review_005) suite=${1:-load} ;;
    *) echo "Use run.sh load, queries, outage ou review_005" >&2; exit 2 ;;
esac
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
pgbin=$(python -c 'from pathlib import Path; from importlib.util import find_spec; print(Path(find_spec("pgserver").origin).parent / "pginstall" / "bin")')
lab=$(mktemp -d /tmp/truckbox-load.XXXXXX)
mkdir -m 700 "$lab/socket"
"$pgbin/initdb" -D "$lab/db" --no-locale -E UTF8 -A trust > "$lab/init.log"
# Apenas socket Unix, em diretório privado e recém-criado.
"$pgbin/pg_ctl" -D "$lab/db" -l "$lab/postgres.log" -o "-c listen_addresses='' -c unix_socket_directories='$lab/socket' -c port=55439" -w start >/dev/null
trap '"$pgbin/pg_ctl" -D "$lab/db" -m fast -w stop >/dev/null' EXIT
python "$root/$suite.py" "$lab/socket" > "$lab/result.jsonl"
cat "$lab/result.jsonl"
echo "Resultados e cluster local em $lab" >&2
