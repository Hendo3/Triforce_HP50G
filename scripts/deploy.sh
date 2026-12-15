
#!/usr/bin/env bash

set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

die() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

# Internal directory validation.
if [[ "${1:-}" == "--check-new" ]]; then
    awk -v name="$2" '
        /^[[:space:]]*\{[[:space:]]*HOME[[:space:]]*\}/ {
            home = 1
        }
        toupper($1) == name {
            exists = 1
        }
        END {
            if (!home || exists) exit 1
        }
    ' "$3"
    exit
fi

if [[ "${1:-}" == "--check-program" ]]; then
    awk -v name="$2" '
        $1 == name && $3 == "Program" {
            print
            found = 1
        }
        END {
            if (!found) exit 1
        }
    ' "$3"
    exit
fi

[[ $# -eq 1 ]] || die "Usage: $0 <source.rpl>"

SOURCE="$1"
NAME="$(basename "$SOURCE" .rpl)"

PORT="/dev/serial/by-id/usb-HP_Company_HPx9G+_Device-if00-port0"

[[ -f "$SOURCE" ]] || die "Source not found"
[[ -c "$PORT" ]] || die "HP 50g not connected"
[[ -r "$PORT" && -w "$PORT" ]] || die "Serial access denied"

command -v ckermit >/dev/null || die "C-Kermit not installed"

: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not defined}"

export LOCK_DIR="$XDG_RUNTIME_DIR/hp50g-lock"

umask 077

mkdir -p "$LOCK_DIR" logs
chmod 700 "$LOCK_DIR"

# Prevent concurrent deployments.
exec 9>"$LOCK_DIR/deploy.lock"
flock -n 9 || die "Another deployment is running"

python3 scripts/build.py "$SOURCE"

JOB="$(mktemp -d logs/deploy.XXXXXXXX)"

printf '[INFO] Target: %s\n' "$NAME"
printf '[INFO] Device: %s\n' "$(readlink -f "$PORT")"
printf '[INFO] Logs:   %s\n' "$JOB"

cat > "$JOB/session.ksc" <<EOF
set take echo on
set take error on
take scripts/hp50g.ksc
if fail exit 1

set transfer mode manual
set file type binary

log packets $JOB/packets.log

remote directory > $JOB/before.txt
if fail exit 1

run bash scripts/deploy.sh --check-new $NAME $JOB/before.txt
if fail exit 1

send build/$NAME $NAME
if fail exit 1

remote directory > $JOB/after.txt
if fail exit 1

run bash scripts/deploy.sh --check-program $NAME $JOB/after.txt
if fail exit 1

exit 0
EOF

if ckermit -Y -C "take $JOB/session.ksc, exit 1" \
    2>&1 | tee "$JOB/session.log"
then
    printf '[SUCCESS] %s deployed and verified\n' "$NAME"
else
    die "Deployment failed. Inspect $JOB"
fi

if [[ "${1:-}" == "--check-new" ]]; then
    awk -v name="$2" '
        /^[[:space:]]*\{/ {
            directory = $0
        }

        /^[[:space:]]*\{[[:space:]]*HOME[[:space:]]*\}/ {
            home = 1
        }

        toupper($1) == name {
            exists = 1
        }

        END {
            if (!home) {
                print "[ERROR] Unexpected remote directory: " directory > "/dev/stderr"
                print "[ERROR] Expected HOME" > "/dev/stderr"
                exit 1
            }

            if (exists) {
                print "[ERROR] Remote object already exists: " name > "/dev/stderr"
                exit 2
            }

            print "[OK] Remote HOME validated"
            print "[OK] Target name available: " name
        }
    ' "$3"
    exit $?
fi
