# Linux floor (Task 8 of the floor-rollout plan, 2026-12-09)

Measured 2026-12-14 on lima VMs (limactl 2.3.1; the `floor` VM is Debian 12 bookworm aarch64/vz).
Base = a MINIMAL install of the distro, no sudo, no CLT-equivalent. Verdicts: SUPPORTED (kit
WORKS/REASON), REASON-ONLY (no root-free route; one reason names it), OUT (why).


The floor is a fresh VM of the family's minimal image (`limactl create template://<distro>`), then
only root-free user-level actions. Per family, what a minimal install ships and the root-free
route for the floor deps (python >= 3.9, bash >= 3.2, node >= 20 where a door needs it):

| family | minimal install ships | /bin/sh | bash | python3 | curl/wget | sha256 | root-free route for missing deps |
|---|---|---|---|---|---|---|---|
| Debian 12 (netinst/minimal) | dash, coreutils, tar, grep, sed | dash (measured `/bin/sh -> dash`) | measured PRESENT: bash 5.2.15 (`/usr/bin/bash`) | measured PRESENT: python3 3.11.2 (`/usr/bin/python3`, satisfies the 3.9 floor) | measured PRESENT: curl + wget | measured PRESENT: sha256sum (coreutils) | git MEASURED MISSING — a git door's reason names `with admin: apt-get install git` as information only (no root-free route). uv MEASURED MISSING but the root-free route works (curl present → private uv install → uv fetches a private CPython, no admin). Probe: lima `floor` VM (vz/aarch64, Running 2026-12-14, limactl 2.3.1). |
| Ubuntu 24.04 minimal | dash, coreutils | dash | present (5.x) | present (3.12) | curl present | sha256sum | uv route as above for anything newer; python3 already satisfies 3.9. |
| Fedora 40 (cloud/minimal) | bash, coreutils | bash | present | usually present | curl-minimal present | sha256sum | uv route; dnf only "with admin:". |
| Arch (cloud image) | bash, coreutils, pacman | bash | present | absent in base | curl present | sha256sum | uv route; pacman only "with admin:". |
| Alpine 3.20 (minimal) | busybox (ash, ls, etc.), apk | busybox sh | ABSENT | absent | curl OR wget present (busybox) | sha256sum (busybox) | busybox sh IS POSIX: shell doors WORKS; bash-requiring internals get `requires:` headers and the door reasons `needs bash: apk add bash (with admin:)`. uv route works (musl build — the kit's musl detection covers it). |

## Verdicts per family (to be probed on the VM and recorded)

SUPPORTED (kit WORKS/REASON) · REASON-ONLY (no root-free route; one reason names it) · OUT (why).
Discriminant: a family image with curl AND wget removed → the door's reason prints the admin route
as information only, never SILENT.

## Pilot decision (recorded with cost-if-wrong)

Pilot port is tested on Debian 12 only (per the approved plan); the kit is tested on every family
above. Pilot repo = smallest repo by REAL macos_only calls with a user-facing feature and a shell
or pytest suite. MEASURED 2026-12-14 (Task 8 delegate, floor VM): claude-code-transcript-distiller is
smallest numerically (5 calls × 1 file) but its only feature is the macOS/brew-installed `cc-transcript`
CLI — nothing portable to Linux, a port there would be vacuous. DECISION (coordinator): **claude-code-desktop-sync**
— 14 REAL osascript calls × 6 files (the osascript-core shape Task 2 flagged), pytest suite 132 tests on
the VM with 1 git-class error. Cost-if-wrong = one extra VM run later.

## Door behavior on Linux at the floor

Same contract as macOS: each door WORKS or prints ONE reason naming the dependency + root-free
route; never a traceback, never exit-0-empty. The reason line MAY add the distro's admin route as
information only (from /etc/os-release ID/ID_LIKE → apt-get/dnf/pacman/apk/zypper, prefixed
"with admin:") — never run, never the first route (plan rule, from Task 3).


## Raw family table (verbatim from the probe logs)

# Task 8 — Linux family probes (measured 2026-12-14, limactl 2.3.1, aarch64)

Door kit under test: run-to-completion 1.17.5 `lib/door/{door.sh,door-uv.sh,needs}` + `bin/door-kit` + `bin/floor-sandbox.sh` 1.1.0, copied into each VM via `limactl copy`.
Probe method: base-tool measurement (`command -v`, versions, `/bin/sh` link, `/etc/os-release`, musl detection), kit self-test under every available sh (door_version_ge, door_need_python, door_need_uv non-interactive + real install, 3 known-bad downloader discriminants, door_once/door_chase/door_exec/door_root), `floor-sandbox.sh linux` controls.txt + `--probe` via a custom `--runner` (family VMs shell as `bra0002h`, home `/home/bra0002h.guest`, curated PATH `~/floor-bin`).

Template-name substitutions (verified: `template://fedora-40`, `template://arch`, `template://alpine-3.20` do NOT exist in limactl 2.3.1's bundled list — fatal "not found"): fedora-40 → **fedora-41**, arch → **archlinux**, alpine-3.20 → **alpine-3.21**.

| family (VM) | driver | image (from create log) | instance size | /bin/sh | bash | python3 | curl/wget | sha256 | git | pkg mgr | libc |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Debian 12 (`floor`, pre-existing) | vz | debian-12 template | 20GiB disk | dash | 5.2.15 | 3.11.2 | curl+wget | sha256sum | **MISSING** | apt-get | glibc 2.36 |
| Ubuntu 24.04 (`floor-ubuntu-24.04`) | vz | ubuntu-24.04-server-cloudimg-arm64.img (release-20261017), cache 2.4G, disk 3.5GiB→100GiB | 2.3G | dash | 5.2.21 + dash pkg | 3.12.3 | curl+wget (+shasum) | sha256sum | present | apt-get | glibc 2.39 |
| Fedora 41 (`floor-fedora-41`) | vz | Fedora-Cloud-Base-Generic-41-1.4.aarch64.qcow2, cache 1.3G, disk 5GiB→100GiB | 1.0G | bash (no dash) | 5.2.32 | 3.13.0 | curl only (wget MISSING) | sha256sum (no shasum) | MISSING | dnf | glibc 2.40 |
| Arch (`floor-arch`) | **qemu** (vz cannot boot the 2022 arch-boxes image on macOS 27: guest stops 1s after boot, verified twice) | Arch-Linux-aarch64-cloudimg-20220323.0.qcow2 (arch-boxes), cache 447M, disk 2GiB→100GiB | 1.1G | bash | 5.1.16 | 3.10.3 | curl only | sha256sum | MISSING | pacman | glibc 2.35 |
| Alpine 3.21 (`floor-alpine-3.21`) | vz | alpine-3.21.10-aarch64-uefi-cloudinit-r0.qcow2, cache 289M, disk 396MiB→100GiB | 234M | busybox | **fake**: /bin/bash is a 29-byte ash shim, `declare -A` fails | 3.12.16 | **curl MISSING**, wget (busybox) | sha256sum (busybox) | MISSING | apk | **musl** + /lib/ld-musl-aarch64.so.1 |

os-release: ubuntu ID=ubuntu ID_LIKE=debian 24.04 · fedora ID=fedora 41 (no ID_LIKE) · archarm ID=archarm ID_LIKE=arch · alpine ID=alpine 3.21.10 · debian ID=debian 12 (no ID_LIKE).

## Kit verdicts per family (all measured in-VM)

| check | Debian 12 | Ubuntu 24.04 | Fedora 41 | Arch (qemu) | Alpine 3.21 |
|---|---|---|---|---|---|
| kit selftest under each available sh | (Task 5 receipts: kit 221/0 on this VM) | PASS 12/12 under sh, dash, bash, busybox sh | PASS 12/12 under sh, bash | PASS 12/12 under sh, bash | PASS 12/12 under sh(busybox), "bash"(ash shim), busybox sh |
| door_need_python 3.9 | WORKS /usr/bin/python3 | WORKS | WORKS | WORKS | WORKS (3.12.16 present — draft said absent; measurement corrects it) |
| door_need_uv non-interactive (stdin=/dev/null) | REASON 1 `needs uv:` | REASON 1 `needs uv:` | REASON 1 `needs uv:` | REASON 1 `needs uv:` | REASON 1 `needs uv:` |
| door_need_uv REAL install (TTY+allow) | WORKS (Task 5) | WORKS uv-aarch64-unknown-linux-**gnu** | WORKS gnu | WORKS gnu | WORKS **musl** via busybox wget — musl detection correct (sha 37fbb7c5…) |
| discriminant A: no curl/wget on PATH | REASON `needs curl or wget:` | REASON (dash/bash/sh; busybox caveat below) | REASON | REASON | REASON |
| discriminant B: stub curl exits 1 | REASON `needs network:` | REASON | REASON | REASON | REASON (musl URL) |
| discriminant C: stub curl serves garbage | REASON `needs a verified uv:` checksum mismatch, nothing left installed | same | same | same | same |
| floor-sandbox controls.txt via runner | EXIT:0 (Task 5 lab runs) | EXIT:0 (assoc passes under GNU bash 5.2) | EXIT:0 | EXIT:0 | EXIT:1 — assoc.sh fails `declare: not found` because /bin/bash is ash (correct POSIX behavior); plain.sh passes |
| floor-sandbox --probe door_need_uv | REASON 1 | REASON 1 | REASON 1 | REASON 1 | REASON 1 |
| sh-level controls plain/assoc | — | plain PASS, assoc FAIL 127 under dash | plain PASS, assoc PASS (sh=bash) | plain PASS, assoc PASS (sh=bash) | plain PASS, assoc FAIL 127 under busybox sh |

busybox caveat: on ubuntu's busybox build, `command -v wget` resolves busybox's internal wget applet even when PATH has no wget, so discriminant A cannot be simulated by PATH-stripping under busybox sh (fresh-shell test confirmed rc=0 via the applet). On real Alpine the wget applet is genuinely present, so this does not weaken the REASON contract; dash/bash/sh prove the no-downloader REASON on every family.

## Family verdicts

- **Debian 12: SUPPORTED** — kit WORKS/REASON; git missing but that is a per-door reason (`with admin: apt-get install git` is the admin route; uv route root-free and proven).
- **Ubuntu 24.04: SUPPORTED** — everything present incl. git; kit fully green.
- **Fedora 41: SUPPORTED** — wget missing but curl present → uv route works; kit fully green.
- **Arch (archlinux template): SUPPORTED** — curl present, pacman admin-only; kit green under qemu. Host caveat: the bundled aarch64 image (arch-boxes 2022, ID=archarm) does not boot under vz on macOS 27; qemu driver required.
- **Alpine 3.21: SUPPORTED for POSIX-sh doors + uv (musl) route; REASON-ONLY for GNU-bash>=4 features** — /bin/sh is busybox (POSIX, kit green under it), but there is no real bash (the /bin/bash shim is ash), no curl (busybox wget suffices for uv), python3 present. bash>=4 internals must carry `requires:` headers and the door reasons `needs bash:` with `with admin: apk add bash` as information only.

## Findings for the coordinator

1. `door_need_python`'s reason line (kit 1.17.5) still names `xcode-select --install` even on Linux; the plan's "with admin: apt-get/dnf/pacman/apk from os-release" information line is NOT yet emitted on Linux. Classifier still matches via `needs <token>:`, so verdicts stay REASON, but the admin-route hint is missing — candidate kit fix in rtc's next instance.
2. Template names fedora-40 / arch / alpine-3.20 don't exist in limactl 2.3.1; the draft's family labels map to fedora-41 / archlinux / alpine-3.21.
3. Draft corrections from measurement: Ubuntu 24.04 cloud image SHIPS git; Alpine 3.21 cloud image SHIPS python3 3.12 but has NO curl and NO real bash; Arch image is archarm (ID_LIKE=arch) and needs the qemu driver on this host.
4. Root-free bootstrap sizes on the floor VM (Debian 12): private pinned uv 31M (`~/.local/share/door-kit`), uv-managed CPython 3.9.25 + 3.11.18 plus pytest venvs ≈ 180M under `~/.local/share/uv`, inv venvs 11M + 2.9M.
