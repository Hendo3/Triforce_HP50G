#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
mode=${1:-}
case "$mode" in
    build|new|replace)
        [[ $# -eq 2 && -f "$2" ]] || die 'Open and save a User RPL source file first'
        source=$(realpath -e -- "$2")
        [[ "$source" == "$ROOT/src/userrpl/"*.rpl ]] || die 'Expected .rpl inside src/userrpl/'
        case "$mode" in
            new) exec bash scripts/deploy.sh "$source" ;;
            replace) exec bash scripts/deploy.sh "$source" --replace ;;
        esac
        ;;
    diagnose) [[ $# -eq 1 ]] || die 'Unexpected diagnostic arguments' ;;
    *) die 'Usage: editor.sh {build|new|replace} <file.rpl> | diagnose' ;;
esac
# Share the existing CLI lock for standalone build and diagnosis.
: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not defined}"
export LOCK_DIR="$XDG_RUNTIME_DIR/hp50g-lock"
umask 077
mkdir -p -- "$LOCK_DIR"
chmod 700 -- "$LOCK_DIR"
exec 9>"$LOCK_DIR/deploy.lock"
flock -n 9 || die 'Another HP50g operation is running'
if [[ $mode == build ]]; then
    exec python3 scripts/build.py "$source"
fi
PORT='/dev/serial/by-id/usb-HP_Company_HPx9G+_Device-if00-port0'
[[ -c "$PORT" ]] || die 'HP 50g not connected'
[[ -r "$PORT" && -w "$PORT" ]] || die 'Serial access denied'
command -v ckermit >/dev/null || die 'C-Kermit not installed'
mkdir -p logs
JOB=$(mktemp -d logs/diagnose.XXXXXXXX)
printf '[INFO] Device: %s\n[INFO] Logs: %s\n' "$(readlink -f "$PORT")" "$JOB"
cat > "$JOB/session.ksc" <<EOF
set take echo on
set take error on
take scripts/hp50g.ksc
set transfer mode manual
set file type binary
log packets $JOB/packets.log
remote directory > $JOB/directory.txt
if fail exit 1
exit 0
EOF
ckermit -Y -C "take $JOB/session.ksc, exit 1" 2>&1 | tee "$JOB/session.log"
[[ -s "$JOB/directory.txt" ]] || die 'No remote directory received'
cat "$JOB/directory.txt"
printf '[OK] Remote directory received\n'
