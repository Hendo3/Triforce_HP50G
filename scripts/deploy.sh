#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
STAGE=DEVSTG
PORT='/dev/serial/by-id/usb-HP_Company_HPx9G+_Device-if00-port0'

die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

# Internal helpers run from C-Kermit. They must not acquire the deploy lock.
case "${1:-}" in
    --check)
        [[ $# -eq 4 ]] || die 'Invalid internal check'
        awk -v mode="$2" -v name="$3" -v stage="$STAGE" '
            { sub(/\r$/, "", $0) }
            /^[[:space:]]*\{/ {
                headers++
                directory = $0
                if ($0 ~ /^[[:space:]]*\{[[:space:]]*HOME[[:space:]]+DEV[[:space:]]*\}/)
                    workspace++
            }
            toupper($1) == name {
                targets++
                if ($1 == name && $3 == "Program") {
                    programs++
                    target_size = $2
                    target_crc = $4
                }
            }
            toupper($1) == stage {
                stages++
                if ($1 == stage && $3 == "Program") {
                    staged_programs++
                    stage_size = $2
                    stage_crc = $4
                }
            }
            function fail(msg) {
                print "[ERROR] " msg > "/dev/stderr"
                exit 1
            }
            END {
                if (headers != 1 || workspace != 1)
                    fail("Expected HOME DEV; got: " directory)
                if (mode == "new") {
                    if (targets) fail("Remote object already exists: " name)
                } else {
                    if (targets != 1 || programs != 1)
                        fail("Expected exactly one Program: " name)
                }
                if (mode == "replace" || mode == "clean" || mode == "new" || mode == "created") {
                    if (stages) fail("Staging object already exists: " stage)
                } else if (mode == "staged" || mode == "installed") {
                    if (stages != 1 || staged_programs != 1)
                        fail("Expected staging Program: " stage)
                    if (mode == "installed") {
                        # HP directory sizes include the variable name (1 byte per ASCII character).
                        if (target_size !~ /^[0-9]+([.][0-9]*)?$/ || stage_size !~ /^[0-9]+([.][0-9]*)?$/)
                            fail("Invalid remote size metadata")
                        if (target_crc !~ /^[0-9]+[.]?$/ || stage_crc !~ /^[0-9]+[.]?$/)
                            fail("Invalid remote checksum metadata")
                        target_normalized = target_size - length(name)
                        stage_normalized = stage_size - length(stage)
                        if (target_normalized < 0 || stage_normalized < 0 || target_normalized != stage_normalized || target_crc + 0 != stage_crc + 0)
                            fail("Target and staging metadata differ after name normalization")
                        print "[OK] Normalized sizes and HP checksums match"
                    }
                } else {
                    fail("Invalid check mode: " mode)
                }
                print "[OK] Remote check: " mode
            }
        ' "$4"
        exit 0
        ;;
    --verify-binary)
        [[ $# -eq 2 ]] || die 'Invalid internal binary check'
        [[ -s "$2" ]] || die "Missing or empty binary: $2"
        [[ $(head -c 8 -- "$2") == HPHP49-C ]] || die "Invalid HP header: $2"
        kind=$(LC_ALL=C file -b -- "$2")
        printf '[INFO] %s: %s\n' "$2" "$kind"
        [[ $kind == 'HP 49 binary - Rev C (PROG)' ]] || die "Not a recognized HP Program: $2"
        sha256sum -- "$2" > "$2.sha256"
        chmod a-w -- "$2" "$2.sha256"
        exit 0
        ;;
esac

[[ $# -eq 1 || $# -eq 2 ]] || die "Usage: $0 <source.rpl> [--replace]"
SOURCE=$1
MODE=new
if [[ $# -eq 2 ]]; then
    [[ $2 == --replace ]] || die "Unknown option: $2"
    MODE=replace
fi
[[ -f "$SOURCE" && $SOURCE == *.rpl ]] || die 'Expected an existing .rpl source'
NAME=$(basename -- "$SOURCE" .rpl)
[[ $NAME =~ ^[A-Z][A-Z0-9]{0,7}$ ]] || die "Invalid target name: $NAME"
[[ $NAME != "$STAGE" ]] || die "Reserved staging name: $STAGE"
[[ -c "$PORT" ]] || die 'HP 50g not connected'
[[ -r "$PORT" && -w "$PORT" ]] || die 'Serial access denied'
for cmd in ckermit python3 flock awk file cmp sha256sum; do
    command -v "$cmd" >/dev/null || die "Missing command: $cmd"
done
: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is not defined}"
export LOCK_DIR="$XDG_RUNTIME_DIR/hp50g-lock"
umask 077
mkdir -p -- "$LOCK_DIR" logs
chmod 700 -- "$LOCK_DIR"
exec 9>"$LOCK_DIR/deploy.lock"
flock -n 9 || die 'Another deployment is running'

python3 scripts/build.py "$SOURCE"
JOB=$(mktemp -d logs/deploy.XXXXXXXX)
SESSION="$JOB/session.ksc"
BACKUP=''
if [[ $MODE == replace ]]; then
    BACKUP="backups/replaced/${JOB##*/}"
    mkdir -p backups/replaced
    mkdir -- "$BACKUP"
fi
printf '[INFO] Target: %s (%s)\n[INFO] Device: %s\n[INFO] Logs: %s\n' "$NAME" "$MODE" "$(readlink -f "$PORT")" "$JOB"
[[ -z $BACKUP ]] || printf '[INFO] Backup: %s\n' "$BACKUP"

cat > "$SESSION" <<KSC
set take echo on
set take error on
take scripts/hp50g.ksc
if fail exit 1
set transfer mode manual
set file type binary
log packets $JOB/packets.log
remote host HOME
remote host DEV
remote directory > $JOB/before.txt
run bash scripts/deploy.sh --check $MODE $NAME $JOB/before.txt
if fail exit 1
KSC

if [[ $MODE == new ]]; then
    cat >> "$SESSION" <<KSC
send build/$NAME $NAME
remote directory > $JOB/after.txt
run bash scripts/deploy.sh --check created $NAME $JOB/after.txt
if fail exit 1
KSC
else
    cat >> "$SESSION" <<KSC
get $NAME $BACKUP/original.hp
run bash scripts/deploy.sh --verify-binary $BACKUP/original.hp
if fail exit 1
send build/$NAME $STAGE
remote directory > $JOB/staged.txt
run bash scripts/deploy.sh --check staged $NAME $JOB/staged.txt
if fail exit 1
get $STAGE $BACKUP/staged.hp
run bash scripts/deploy.sh --verify-binary $BACKUP/staged.hp
if fail exit 1
remote host '$STAGE' RCL '$NAME' STO
remote directory > $JOB/installed.txt
run bash scripts/deploy.sh --check installed $NAME $JOB/installed.txt
if fail exit 1
get $NAME $BACKUP/installed.hp
run bash scripts/deploy.sh --verify-binary $BACKUP/installed.hp
if fail exit 1
run cmp $BACKUP/staged.hp $BACKUP/installed.hp
if fail exit 1
echo [OK] Binary match
remote host '$STAGE' PURGE
remote directory > $JOB/after.txt
run bash scripts/deploy.sh --check clean $NAME $JOB/after.txt
if fail exit 1
KSC
fi
printf '\nexit 0\n' >> "$SESSION"

if ckermit -Y -C "take $SESSION, exit 1" 2>&1 | tee "$JOB/session.log"; then
    printf '[SUCCESS] %s deployed and verified (%s)\n' "$NAME" "$MODE"
else
    printf '[ERROR] Deployment failed. Inspect %s\n' "$JOB" >&2
    if [[ $MODE == replace ]]; then
        printf '[WARN] Remote state may be partial. Do not retry blindly.\n[INFO] Inspect backup: %s\n' "$BACKUP" >&2
    else
        printf '[WARN] Check the remote directory before retrying.\n' >&2
    fi
    exit 1
fi
