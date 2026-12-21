# BP028_checker.sh: ANSSI-BP-028 compliance audit with MIRE scoring

`BP028_checker.sh` checks a Linux host against the ANSSI guide
**"Configuration recommendations of a GNU/Linux system"** (ANSSI-BP-028 v2.0, 03/10/2022).
It assesses each of the 80 recommendations (R1 to R80) and works out which hardening
level the host reaches: M (Minimal), I (Intermediary), R (Enhanced) or E (High). These are the letters of the French
edition; the English edition writes them M, I, E, H.
It can also produce a self-contained, interactive HTML report and a detailed JSON report.

It is a single, standalone POSIX shell script: no agent, no network connection, nothing to install.

> Independent tool, not affiliated with or endorsed by ANSSI.

## The guide

| Edition | Reference | PDF |
|---|---|---|
| French | ANSSI-BP-028 v2.0 | <https://messervices.cyber.gouv.fr/documents-guides/fr_np_linux_configuration-v2.0.pdf> |
| English | ANSSI-BP-028-EN v2.0 | <https://messervices.cyber.gouv.fr/documents-guides/linux_configuration-en-v2.pdf> |

## Why this tool

The guide sorts its recommendations into four levels. They are cumulative: to target R, you apply M, I and R.
In practice, reading an 80-page PDF does not tell you where a given server stands. This tool answers two questions:

- **Which level does this host actually reach?** For each level it computes a score and a reached or not-reached verdict.
- **What must be fixed first?** Deviations are listed in MIRE priority order: a Minimal gap before an Intermediary one.

Not everything can be checked by a script. Hardware choices, firmware settings, organisational measures and
justification of exposed services need a human, so those items are reported as **To check** rather than
counted as passes or failures.

## Quick start

```sh
sudo sh BP028_checker.sh                        # target level I (default), terminal summary
sudo sh BP028_checker.sh -H report.html         # interactive HTML report
sudo sh BP028_checker.sh -l R -j report.json    # target level R, JSON output
sudo sh BP028_checker.sh -q -l M && echo "Minimal level reached"   # quiet, true or false only
```

Run it as root to get a complete result. Without root, checks that need privileged access, such as reading
`/etc/shadow`, `sudoers` or `/boot`, are reported as *Skipped*, and a level cannot be reached while checks are skipped.

### Options

| Option | Description |
|---|---|
| `-l, --level M\|I\|R\|E` | Target level (default `I`, or environment variable `ANSSI_LEVEL`) |
| `-a, --all` | Show every recommendation, not only those up to the target level (all are evaluated anyway) |
| `-e, --exclude R13,R53` | Declared exceptions: reported as *Excluded*, not scored |
| `-o, --only R9,R12` | Evaluate only these recommendations (the level reached is then not computed) |
| `-f, --fast` | Skip long checks (file system walk, `systemd-analyze security`) |
| `-s, --scan-paths "/ /var"` | Restrict the file system walk used by R53, R54, R56 and R57 |
| `--scan-home` | Include `/home` in the file system walk (excluded by default) |
| `-j, --json FILE` | Write the JSON report (`-` for standard output) |
| `-H, --html FILE` | Write the self-contained HTML report |
| `--log FILE` | Detailed log of every verification |
| `-v` / `-q` | Verbose / quiet (MIRE summary only) |
| `--no-color`, `-h`, `-V` | No colours, help, version |

Exit code: `0` target level reached, `1` not reached, `2` usage error. You can use it as a CI or compliance gate.

## Results and scoring

| Status | Meaning | Scored |
|---|---|---|
| Compliant | automatic check passed | yes |
| Non-compliant | automatic check failed | yes |
| Partial | only part of the items comply | yes, as a failure |
| To check | human review needed | no |
| N/A | does not apply (architecture, LSM not in use, …) | no |
| Skipped | not assessed (no root rights, `--fast`) | blocks the level |
| Excluded | declared exception (`--exclude`) | no |

- **Level score** = compliant / (compliant + non-compliant + partial), over the recommendations of that level.
- **Cumulative score** = the same, from M up to the level.
- **A level is reached** when every automatic check from M up to that level is compliant and none was skipped.

**Containers.** In a container (LXC, Docker, Podman, systemd-nspawn), the kernel, boot chain and hardware belong to the host.
The script detects it and reports those recommendations as N/A (R1 to R11, R14 to R27, R29, R45 to R49, R73);
the level it computes then covers the container's own scope only. Audit the host separately.

## Dependencies

Required, as found on any Linux base system:

- a POSIX shell: `dash`, `bash`, `busybox sh`, …;
- `awk`, `sed`, `grep`, `find`, `stat`, `od`, `sort`, `cut`, `tr`, `head`, `getent`, `ps`, `mktemp`, `readlink`.

Optional: the related checks use these tools when they are present. When one is missing, the result is reported as
*To check* or *N/A* instead of failing.

| Tool | Used for |
|---|---|
| GNU `find` (`-printf`) | fast detection of unowned files (falls back to `-nouser`/`-nogroup`) |
| `ss` (iproute2) | listening services (R64, R74, R78 to R80) |
| `systemctl`, `systemd-analyze` | service state, service sandboxing score (R62, R65) |
| `sshd` | effective SSH configuration (`sshd -T`, R63) |
| `mokutil` | Secure Boot state and UEFI keys (R3, R4) |
| `getcap` | file capabilities (R64) |
| `auditctl` | loaded audit rules (R33, R73) |
| `semanage`, `aa-status` | SELinux and AppArmor details (R45, R47) |
| `dpkg` / `rpm` / `pacman` / `apk` | package ownership of setuid files, installed packages (R56, R58) |

Viewing the HTML report only needs a web browser.

Tested on Arch Linux, Debian 13 and Rocky Linux 9 (run with `bash` and `dash`); the syntax is also checked with `busybox sh`. 