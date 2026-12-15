# HP 50g Development Environment

A Linux-native development workspace for the physical HP 50g graphing calculator, focused on reproducible User RPL development, safe program deployment, and experimental graphics and computation.

The project treats the HP 50g as a programmable computing platform: source code is edited on a modern workstation, transferred over USB, and executed on real calculator hardware.

*PROJECT TRIFORCE: the first procedural graphics experiment, rendered entirely on the calculator without external image assets.*

## Project status

| Component | Status |
| --- | --- |
| Native Linux USB support | Validated |
| Bidirectional Kermit communication | Validated |
| Native HOME archive | Acquired; restoration not tested |
| User RPL build and deployment | Validated |
| Dedicated remote workspace | Implemented: `{ HOME DEV }` |
| Staged replacement and binary verification | Implemented |
| VS Code integration | Installed and tested on the development workstation |
| Procedural graphics | Validated on physical hardware |
| System RPL toolchain | Planned |
| Automatic rollback and recovery | Planned |


## Architecture

```mermaid
flowchart TD
    A[VS Code / User RPL source] --> B[Python build script]
    B --> C[HP ASCII transfer artifact]
    C --> D[Bash deployment CLI]
    D --> E[C-Kermit]
    E --> F[Linux USB serial / hp4x]
    F --> G[HP 50g Kermit server]
    G --> H[HOME / DEV]
    H --> I[Native RPL program execution]
    H -->|Binary objects and metadata| D
    D --> J[Local backups and logs]
```

The build stage generates HP ASCII transfer files. It is not a standalone RPL compiler: the calculator parses the source and creates the executable RPL object during import.

### Tested environment

| Component | Configuration |
| --- | --- |
| Host | Arch Linux, x86-64 |
| Kernel at initial validation | `6.18.67-1-lts` |
| Calculator | HP 50g |
| USB VID:PID | `03f0:0121` |
| Linux driver module | `usb_serial_simple` |
| USB serial driver | `hp4x` |
| Transport | USB serial character device |
| Protocol | Kermit |
| C-Kermit package | `ckermit` 9.0.302-12 |
| Editor | VS Code |
| Target language | User RPL |

## Repository layout

```text
hp50g/
├── .vscode/
│   ├── extensions/hp50g-rpl/  # Local language extension
│   ├── keybindings.example.json
│   ├── settings.json
│   └── tasks.json
├── backups/                  # Local calculator objects and archives
│   ├── initial/
│   └── replaced/
├── benchmarks/               # Rendering experiments and measurements
├── build/                    # Generated transfer artifacts
├── docs/images/              # Hardware validation photographs
├── logs/                     # Runtime and protocol logs
├── scripts/
│   ├── build.py              # UTF-8 to HP ASCII conversion
│   ├── deploy.sh             # New and staged replacement deployments
│   ├── diagnose.ksc          # Interactive communication investigation
│   ├── editor.sh             # VS Code task wrapper
│   └── hp50g.ksc             # C-Kermit configuration
├── src/
│   ├── sysrpl/               # Reserved for future System RPL work
│   └── userrpl/
│       └── TRIFORCE.rpl      # Procedural scanline renderer
├── .gitignore
├── README.md
└── LICENSE
```

Generated artifacts, local backups, dumps and logs are intentionally excluded from Git. Keep independent copies of important calculator backups.

## Getting started

### 1. Install host dependencies

On Arch Linux:

```bash
sudo pacman -S --needed python bash ckermit util-linux file gawk coreutils diffutils git usbutils
```

VS Code is optional for CLI usage. Run the commands below from the project root.

### 2. Connect the calculator

Power on the HP 50g and connect its USB cable. Check device enumeration and permissions:

```bash
lsusb -d 03f0:0121
lsusb -t
ls -l /dev/serial/by-id/

PORT=/dev/serial/by-id/usb-HP_Company_HPx9G+_Device-if00-port0
readlink -f "$PORT"
test -r "$PORT" && test -w "$PORT" && echo 'Serial access OK'
```

The tested system uses a dynamic ACL to grant the active desktop user serial access without root. Other systems may require appropriate device permissions. The current configuration assumes one compatible HP device; the USB identifier contains no unique hardware serial number.

### 3. Prepare the HP 50g

Use RPN mode and select USB communication. From the normal stack, the following system flag settings select USB and binary transfer (record existing values before changing them):

```text
-33 CF
-78 CF
-35 SF
```

Create the dedicated workspace once, only if `DEV` does not already exist in HOME:

```text
HOME
'DEV' CRDIR
DEV
```

Run `SERVER` on the calculator to enable its Kermit server. Keep it powered on during transfers. The deployment CLI navigates to `HOME DEV` automatically and verifies the directory before writing.

### 4. Build a program

Create a UTF-8 file under `src/userrpl/`, for example `DEMO.rpl`:

```text
«
    2 3 +
»
```

```bash
python3 scripts/build.py src/userrpl/DEMO.rpl
```

The generated artifact is `build/DEMO`. The initial converter supports ASCII and the Unicode RPL program delimiters `«` and `»`. Other HP-specific characters may require their ASCII escape sequences, such as `\->` for the right arrow. Unsupported Unicode fails the build rather than being silently discarded.

Target names follow a project convention: one to eight uppercase ASCII alphanumeric characters, beginning with a letter. `DEVSTG` is reserved for staging. These are project restrictions, not general RPL language limits.

### 5. Deploy or update

Close manual Kermit sessions first. Ensure the calculator is in server mode.

```bash
# Install a new program (refuses an existing target)
./scripts/deploy.sh src/userrpl/DEMO.rpl

# Replace an existing program explicitly
./scripts/deploy.sh src/userrpl/DEMO.rpl --replace
```

After deployment, exit server mode on the calculator with `ON`, open `VAR`, and execute the program. `DEMO` should leave `5` on the stack.

The new-program path checks the remote directory and object type. The replacement path additionally preserves the previous binary and verifies the staged and installed objects byte for byte.

## Deployment safety

Replacement uses a staged update rather than changing the calculator's global overwrite flag:

1. Verify the remote workspace and the existing target's type.
2. Download the original program and validate its binary signature.
3. Upload the new program under the reserved `DEVSTG` name.
4. Validate and download the staged program.
5. Copy the staged object to the target using remote `RCL` and `STO`.
6. Compare normalized sizes and HP checksums, then download the installed object and compare it byte for byte with the staged binary.
7. Remove staging only after successful verification.

Per-deployment logs are saved under `logs/deploy.XXXXXXXX/`; replacement backups are stored under `backups/replaced/deploy.XXXXXXXX/`. Binary snapshots include SHA-256 manifests and are made read-only to prevent accidental modification.

A failed replacement can leave the target changed or a staging object present. **Do not retry blindly.** Inspect the session log, packet log, remote directory and local backups first. A residual `DEVSTG` blocks subsequent deployments. Automatic rollback is not implemented, and the operation is not atomic.

The shared `flock` protects cooperating project scripts. The private UUCP lock directory does not coordinate with unrelated serial applications using a different lock location.

## VS Code integration

The local declarative extension provides User RPL syntax highlighting, snippets and delimiter pairing. Open the project with `code .`, trust the workspace, and install **HP 50g User RPL** from the workspace extension recommendations if required.

| Task | Optional shortcut |
| --- | --- |
| `HP50g: Build` | `Ctrl+Shift+B` |
| `HP50g: Deploy new` | `Ctrl+K`, `Ctrl+D` |
| `HP50g: Replace existing` | `Ctrl+K`, `Ctrl+R` |
| `HP50g: Diagnose` | `Ctrl+K`, `Ctrl+H` |

Merge `.vscode/keybindings.example.json` into your user keybindings to enable the optional shortcuts. Save source files before running tasks. No deployment occurs automatically on save.

## Communication diagnostics

Run a read-only diagnostic using the editor wrapper:

```bash
bash scripts/editor.sh diagnose
```

For a manual Kermit session:

```bash
mkdir -p "$XDG_RUNTIME_DIR/hp50g-lock"
chmod 700 "$XDG_RUNTIME_DIR/hp50g-lock"
LOCK_DIR="$XDG_RUNTIME_DIR/hp50g-lock" ckermit -Y
```

Inside C-Kermit, with the HP server running:

```text
take scripts/hp50g.ksc
show communications
remote directory
exit
```

The configuration uses a nominal baud rate of 9600, no flow control or parity, block check type 3, and a send packet length of 80. The baud rate does not represent measured USB throughput.

Common findings from development:

| Symptom | Interpretation / action |
| --- | --- |
| `/var/lock: Permission denied` | Use the private `LOCK_DIR` supported by the Arch C-Kermit build. |
| `Can't condition line` / speed unknown | Check for USB disconnection or re-enumeration; close the old session and reopen the current device. |
| `Too many retries` | Verify server state and physical connection; inspect packet logs. |
| Unexpected remote directory | Do not transfer until the correct workspace is confirmed. |
| `Program` vs `PROG` | Remote listings and Linux `file` use different type names. |
| Different sizes, identical checksums | Directory sizes include the variable name; compare normalized sizes and verify actual binary contents. |

The persistent udev symlink follows the newly enumerated device, but an already-open file descriptor does not. A new session is required after a disconnect. Long-term USB reliability has not been independently established.

## Calculator backup

The initial native `HOME` archive is stored locally as `backups/initial/homebase` and was identified by `file` as `HP 49 binary - Rev C (BACKUP)`. Its SHA-256 manifest is stored alongside the original `PPAR.hp` snapshot.

```bash
(cd backups/initial && sha256sum -c SHA256SUMS)
```

This checks local file integrity only. The archive is not a full firmware or memory-port image, and restoration has not been tested. Avoid running `RESTORE` on the physical device merely to test the backup; use an isolated compatible emulator when validating recovery.

## References

- [Linux USB serial simple driver](https://github.com/torvalds/linux/blob/master/drivers/usb/serial/usb-serial-simple.c)
- [C-Kermit Project](https://www.kermitproject.org/)
- [C-Kermit package for Arch Linux](https://archlinux.org/packages/extra/x86_64/ckermit/)
- [HP 50g programming with Kermit — reference implementation](https://github.com/picomatic/hp50g-programming-kermit)
- [HP calculator documentation and software archive](https://www.hpcalc.org/)
- [VS Code extension guides](https://code.visualstudio.com/api)

---

Built for real hardware. No unnecessary cloud services. No external rendering engine. Just RPL, Linux, and a remarkably capable calculator.

**Because calculating integrals was not enough.**

![MIT](https://img.shields.io/badge/License-MIT-yellow.svg)

