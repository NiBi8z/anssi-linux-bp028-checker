#!/bin/sh
#
#################################################################################
#
#   BP028_checker.sh - Compliance audit against the ANSSI-BP-028 v2.0 guide
#   "Configuration recommendations of a GNU/Linux system" (03/10/2022)
#
#   Standalone script (POSIX sh), no dependency.
#
#   MIRE reading (guide, section 1.2): each recommendation is marked
#   M . . . (Minimal), M I . . (Intermediary), M I R . (Enhanced) or
#   M I R E (High). Levels are cumulative: targeting R = applying M+I+R.
#
#   Possible results per recommendation:
#     CONFORME       automatic check passed
#     NON CONFORME   automatic check failed
#     PARTIEL        only part of the items comply
#     A VERIFIER     human review needed (organisational, context)
#     N/A            not applicable (architecture, LSM missing...)
#     IGNORE         not assessed (no root rights, --fast)
#     EXCLU          declared exception (--exclude)
#
#   MIRE scoring:
#     level score         = compliant / (compliant + non-compliant + partial)
#     MIRE level reached  = highest level whose automatic checks,
#                           cumulated from M, are all compliant
#                           and have all been assessed (no IGNORE)
#
#   Reports: -j report.json (rich JSON) and -H report.html (interactive offline
#   report). For each recommendation: result, guide text, rationale, check
#   method and source code, remediation, limitations. Knowledge base and HTML
#   template are stored at the end of this file (editable).
#
#   Exit code: 0 target level reached, 1 not reached, 2 usage error
#
#################################################################################
#
    set -u

    ANSSI_VERSION="1.1.0"
    ANSSI_GUIDE="ANSSI-BP-028 v2.0"
    ANSSI_PROG=$(basename "$0")
    # Script path: the knowledge base and the HTML template are stored at its end
    ANSSI_SELF="$0"

    Usage() {
        cat <<EOF
Usage : ${ANSSI_PROG} [options]

Audit de conformite au guide ${ANSSI_GUIDE} avec scoring MIRE.
A lancer en root pour un resultat complet : sudo sh ${ANSSI_PROG}

Options :
  -l, --level M|I|R|E    niveau vise (defaut : I, ou variable ANSSI_LEVEL)
  -a, --all              afficher toutes les recommandations, pas seulement
                         celles du niveau vise (toutes sont evaluees)
  -e, --exclude LISTE    exceptions, ex. R13,R53 (comptees EXCLU, hors score)
  -o, --only LISTE       n'evaluer que ces recommandations, ex. R9,R12
  -f, --fast             ignorer les controles longs (parcours disque, systemd-analyze)
  -s, --scan-paths CHEM  restreindre le parcours disque, ex. "/ /var /tmp"
                         (defaut : tous les systemes de fichiers locaux sauf /home)
      --scan-home        inclure /home dans le parcours disque (R53, R54, R56, R57)
  -j, --json FICHIER     ecrire le resultat en JSON ("-" = sortie standard) : pour
                         chaque recommandation, resultat, texte du guide ANSSI,
                         methode de controle, code source du controle, correction
  -H, --html FICHIER     rapport HTML autonome et interactif (meme contenu, hors ligne)
      --log FICHIER      journal detaille des verifications
  -v, --verbose          afficher les details de chaque recommandation
  -q, --quiet            n'afficher que la synthese MIRE
      --no-color         desactiver les couleurs
  -h, --help             cette aide
  -V, --version          version

Exemples :
  sudo sh ${ANSSI_PROG}                       # niveau Intermediaire
  sudo sh ${ANSSI_PROG} -l R -e R13 -j audit.json
  sudo sh ${ANSSI_PROG} -H rapport.html     # puis ouvrir rapport.html dans un navigateur
  sudo sh ${ANSSI_PROG} -q -l M && echo "niveau Minimal atteint"
EOF
    }

    Die() { echo "${ANSSI_PROG}: $1" >&2; exit 2; }

    # Normalise a list of IDs: "13,r53 ANSSI-R9" -> " R13 R53 R9 "
    AnssiIdList() {
        ANSSI_IDL=" "
        for ANSSI_X in $(echo "$1" | tr ',;' '  '); do
            ANSSI_X=$(echo "${ANSSI_X}" | tr '[:lower:]' '[:upper:]' | sed -e 's/^ANSSI-//' -e 's/^R//' -e 's/^0*//')
            case "${ANSSI_X}" in ''|*[!0-9]*) Die "identifiant de recommandation invalide : $1" ;; esac
            ANSSI_IDL="${ANSSI_IDL}R${ANSSI_X} "
        done
        echo "${ANSSI_IDL}"
    }
#
#################################################################################
#
# Options
#
#################################################################################
#
    ANSSI_TARGET="${ANSSI_LEVEL:-I}"
    OPT_ALL=0; OPT_EXCLUDE=" "; OPT_ONLY=""; OPT_FAST=0; OPT_JSON=""; OPT_HTML=""; OPT_LOG=""
    OPT_VERBOSE=0; OPT_QUIET=0; OPT_COLOR="auto"
    ANSSI_SCAN_PATHS="${ANSSI_SCAN_PATHS:-}"
    ANSSI_SCAN_HOME="${ANSSI_SCAN_HOME:-0}"

    while [ $# -gt 0 ]; do
        case "$1" in
            -l|--level)      [ $# -ge 2 ] || Die "option $1 : valeur manquante"; ANSSI_TARGET="$2"; shift ;;
            --level=*)       ANSSI_TARGET="${1#*=}" ;;
            -a|--all)        OPT_ALL=1 ;;
            -e|--exclude)    [ $# -ge 2 ] || Die "option $1 : valeur manquante"; OPT_EXCLUDE="${OPT_EXCLUDE}$(AnssiIdList "$2")"; shift ;;
            --exclude=*)     OPT_EXCLUDE="${OPT_EXCLUDE}$(AnssiIdList "${1#*=}")" ;;
            -o|--only)       [ $# -ge 2 ] || Die "option $1 : valeur manquante"; OPT_ONLY="${OPT_ONLY}$(AnssiIdList "$2")"; shift ;;
            --only=*)        OPT_ONLY="${OPT_ONLY}$(AnssiIdList "${1#*=}")" ;;
            -f|--fast)       OPT_FAST=1 ;;
            --scan-home)     ANSSI_SCAN_HOME=1 ;;
            -s|--scan-paths) [ $# -ge 2 ] || Die "option $1 : valeur manquante"; ANSSI_SCAN_PATHS="$2"; shift ;;
            -j|--json)       [ $# -ge 2 ] || Die "option $1 : valeur manquante"; OPT_JSON="$2"; shift ;;
            --json=*)        OPT_JSON="${1#*=}" ;;
            -H|--html)       [ $# -ge 2 ] || Die "option $1 : valeur manquante"; OPT_HTML="$2"; shift ;;
            --html=*)        OPT_HTML="${1#*=}" ;;
            --log)           [ $# -ge 2 ] || Die "option $1 : valeur manquante"; OPT_LOG="$2"; shift ;;
            -v|--verbose)    OPT_VERBOSE=1 ;;
            -q|--quiet)      OPT_QUIET=1 ;;
            --no-color)      OPT_COLOR="never" ;;
            -h|--help)       Usage; exit 0 ;;
            -V|--version)    echo "${ANSSI_PROG} ${ANSSI_VERSION} (${ANSSI_GUIDE})"; exit 0 ;;
            *)               echo "${ANSSI_PROG}: option inconnue : $1" >&2; Usage >&2; exit 2 ;;
        esac
        shift
    done

    case $(echo "${ANSSI_TARGET}" | tr '[:upper:]' '[:lower:]') in
        m|min|minimal|1)                               ANSSI_TARGET="M"; ANSSI_TARGET_NUM=1; ANSSI_TARGET_NAME="Minimal" ;;
        i|intermediaire|intermédiaire|intermediate|2)  ANSSI_TARGET="I"; ANSSI_TARGET_NUM=2; ANSSI_TARGET_NAME="Intermediaire" ;;
        r|renforce|renforcé|enhanced|3)                ANSSI_TARGET="R"; ANSSI_TARGET_NUM=3; ANSSI_TARGET_NAME="Renforce" ;;
        e|eleve|élevé|high|4)                          ANSSI_TARGET="E"; ANSSI_TARGET_NUM=4; ANSSI_TARGET_NAME="Eleve" ;;
        *) Die "niveau invalide '${ANSSI_TARGET}' (attendu M, I, R ou E)" ;;
    esac

    # JSON on standard output: no text output
    if [ "${OPT_JSON}" = "-" ]; then OPT_QUIET=2; fi
    if [ "${OPT_HTML}" = "-" ]; then Die "option --html : un nom de fichier est attendu"; fi
    # The rich report (JSON/HTML) reads the end of this script: it must be readable
    ANSSI_RICH=0
    if [ -r "${ANSSI_SELF}" ] && grep -q '^#__ANSSI_KB_BEGIN__$' "${ANSSI_SELF}" 2> /dev/null; then ANSSI_RICH=1; fi
    if [ -n "${OPT_HTML}" -a ${ANSSI_RICH} -eq 0 ]; then Die "rapport HTML impossible : le script doit etre lance depuis un fichier (sh ${ANSSI_PROG} -H rapport.html)"; fi

    [ "$(uname -s 2> /dev/null)" = "Linux" ] || Die "ce script ne s'execute que sous Linux"
#
#################################################################################
#
# Environment
#
#################################################################################
#
    ROOTDIR="/"
    MYID=$(id -u 2> /dev/null)
    HAS_SYSTEMD=0; if [ -d /run/systemd/system ]; then HAS_SYSTEMD=1; fi
    # Container (LXC, Docker, Podman, systemd-nspawn...): the kernel, the boot chain and the
    # hardware belong to the host; the related recommendations are reported N/A (ANSSI_HOST_ONLY)
    ANSSI_CONTAINER=""
    if command -v systemd-detect-virt > /dev/null 2>&1; then
        ANSSI_CONTAINER=$(systemd-detect-virt --container 2> /dev/null) || ANSSI_CONTAINER=""
    fi
    if [ -z "${ANSSI_CONTAINER}" -o "${ANSSI_CONTAINER}" = "none" ]; then
        ANSSI_CONTAINER=""
        if [ -s /run/systemd/container ]; then ANSSI_CONTAINER=$(head -n 1 /run/systemd/container 2> /dev/null)
        elif [ -r /proc/1/environ ] && tr '\0' '\n' < /proc/1/environ 2> /dev/null | grep -q '^container=.'; then
            ANSSI_CONTAINER=$(tr '\0' '\n' < /proc/1/environ 2> /dev/null | sed -n 's/^container=//p' | head -n 1)
        elif [ -f /.dockerenv ]; then ANSSI_CONTAINER="docker"
        elif [ -f /run/.containerenv ]; then ANSSI_CONTAINER="podman"
        fi
    fi
    ANSSI_CONTAINER=$(printf '%s' "${ANSSI_CONTAINER}" | tr -cd 'A-Za-z0-9_.-')
    # Hardware, firmware, boot, kernel command line, global kernel settings (kernel.*, fs.*),
    # kernel build, /boot, LSM policy and kernel audit: set on the host, not in a container
    ANSSI_HOST_ONLY="R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 R14 R15 R16 R17 R18 R19 R20 R21 R22 R23 R24 R25 R26 R27 R29 R45 R46 R47 R48 R49 R73"
    FINDBINARY=$(command -v find 2> /dev/null) || Die "commande find introuvable"
    SYSTEMCTLBINARY=$(command -v systemctl 2> /dev/null || true)
    SSBINARY=$(command -v ss 2> /dev/null || true)
    AUDITCTLBINARY=$(command -v auditctl 2> /dev/null || true)
    GETCAPBINARY=$(command -v getcap 2> /dev/null || true)
    PGREPBINARY=$(command -v pgrep 2> /dev/null || true)

    ANSSI_TMPDIR=$(mktemp -d "${TMPDIR:-/tmp}/BP028_checker.XXXXXX") || Die "impossible de creer un repertoire temporaire"
    trap 'rm -rf "${ANSSI_TMPDIR}"' EXIT
    trap 'exit 130' INT TERM
    TEMP_FILE=""; TEMP_FILES=""
    ANSSI_RESULTS="${ANSSI_TMPDIR}/results"; : > "${ANSSI_RESULTS}"

    if [ -n "${OPT_LOG}" ]; then : > "${OPT_LOG}" || Die "journal ${OPT_LOG} inaccessible en ecriture"; fi

    LogText() {
        if [ -n "${OPT_LOG}" ]; then echo "$(date '+%Y-%m-%d %H:%M:%S') [${ANSSI_ID:-init}] $*" >> "${OPT_LOG}"; fi
        return 0
    }

    CreateTempFile() {
        TEMP_FILE=$(mktemp "${ANSSI_TMPDIR}/tmp.XXXXXX") || Die "impossible de creer un fichier temporaire"
    }

    IsRunning() {
        if [ -n "${PGREPBINARY}" ]; then
            ${PGREPBINARY} -x "$1" > /dev/null 2>&1 && return 0
            return 1
        fi
        ps -e -o comm= 2> /dev/null | grep -qx "$1"
    }

    # Colours
    C_RED=""; C_GREEN=""; C_YELLOW=""; C_GREY=""; C_BOLD=""; C_RESET=""
    if [ "${OPT_COLOR}" = "auto" -a -t 1 ]; then
        C_RED=$(printf '\033[1;31m'); C_GREEN=$(printf '\033[1;32m'); C_YELLOW=$(printf '\033[1;33m')
        C_GREY=$(printf '\033[2m'); C_BOLD=$(printf '\033[1m'); C_RESET=$(printf '\033[0m')
    fi

    Out() { if [ ${OPT_QUIET} -eq 0 ]; then printf '%s\n' "$*"; fi; }

    # @data: ANSSI_KCONFIG_FILE
    # Kernel build configuration (R15 to R27)
    ANSSI_KCONFIG_FILE=""
    ANSSI_KREL=$(uname -r 2> /dev/null)
    for ANSSI_FILE in /proc/config.gz /boot/config-${ANSSI_KREL} /usr/lib/modules/${ANSSI_KREL}/config \
                      /lib/modules/${ANSSI_KREL}/config /usr/src/linux-${ANSSI_KREL}/.config /usr/src/linux/.config; do
        if [ -z "${ANSSI_KCONFIG_FILE}" -a -r "${ANSSI_FILE}" ]; then
            case "${ANSSI_FILE}" in
                *.gz) if command -v gzip > /dev/null 2>&1; then CreateTempFile; gzip -dc "${ANSSI_FILE}" > "${TEMP_FILE}" 2> /dev/null && ANSSI_KCONFIG_FILE="${TEMP_FILE}"; fi ;;
                *)    ANSSI_KCONFIG_FILE="${ANSSI_FILE}" ;;
            esac
            if [ -n "${ANSSI_KCONFIG_FILE}" ]; then ANSSI_KCONFIG_SRC="${ANSSI_FILE}"; LogText "kernel build configuration: ${ANSSI_FILE}"; fi
        fi
    done
#
#################################################################################
#
# Recording and displaying results
#
#################################################################################
#
    # MIRE marking of a level: I -> "M I . ."
    AnssiMarking() {
        case $1 in M) echo "M . . ." ;; I) echo "M I . ." ;; R) echo "M I R ." ;; *) echo "M I R E" ;; esac
    }

    # The chapter title is shown only with its first visible recommendation
    ANSSI_CHAPTER=""; ANSSI_CHAPTER_CUR=""
    AnssiChapter() { ANSSI_CHAPTER="$1"; ANSSI_CHAPTER_CUR="$1"; }

    # AnssiBegin <Rnn> <level M|I|R|E> <duration L|M> <root YES|NO> <title>
    # Returns 0 if the recommendation must be evaluated
    AnssiBegin() {
        ANSSI_ID="$1"; ANSSI_LVL="$2"; ANSSI_TITLE="$5"; ANSSI_DETAILS=""
        ANSSI_IN_SCOPE=0
        if [ $(AnssiLevelNum ${ANSSI_LVL}) -le ${ANSSI_TARGET_NUM} ]; then ANSSI_IN_SCOPE=1; fi
        if [ -n "${OPT_ONLY}" ]; then
            case "${OPT_ONLY}" in *" ${ANSSI_ID} "*) ;; *) return 1 ;; esac
        fi
        case "${OPT_EXCLUDE}" in *" ${ANSSI_ID} "*) AnssiRecord EXCLUDED "exception declaree (--exclude)"; return 1 ;; esac
        if [ -n "${ANSSI_CONTAINER}" ]; then
            case " ${ANSSI_HOST_ONLY} " in *" ${ANSSI_ID} "*) AnssiRecord NA "conteneur (${ANSSI_CONTAINER}) : releve du noyau, du demarrage ou du materiel de l'hote, a auditer sur l'hote"; return 1 ;; esac
        fi
        if [ "$4" = "YES" -a ! "${MYID}" = "0" ]; then AnssiRecord SKIPPED "necessite les droits root"; return 1; fi
        if [ "$3" = "M" -a ${OPT_FAST} -eq 1 ]; then AnssiRecord SKIPPED "controle long ignore (--fast)"; return 1; fi
        LogText "start: ${ANSSI_TITLE}"
        return 0
    }

    # AnssiEnd <OK|FAIL|PARTIAL|MANUAL|NA> [details]
    AnssiEnd() {
        if [ $# -ge 2 ]; then AnssiDetail "$2"; fi
        AnssiRecord "$1" "${ANSSI_DETAILS}"
    }

    AnssiRecord() {
        ANSSI_STATUS="$1"
        # Full details for the report (capped at 20000 characters), truncated on screen
        ANSSI_DFULL=$(echo "$2" | tr '|\n\t' '/  ' | sed 's/  */ /g; s/^ //; s/ $//' | cut -c1-20000)
        ANSSI_D=$(printf '%s' "${ANSSI_DFULL}" | cut -c1-1000)
        case ${ANSSI_STATUS} in
            OK)       ANSSI_LABEL="${C_GREEN}CONFORME${C_RESET}" ;;
            FAIL)     ANSSI_LABEL="${C_RED}NON CONFORME${C_RESET}" ;;
            PARTIAL)  ANSSI_LABEL="${C_YELLOW}PARTIEL${C_RESET}" ;;
            MANUAL)   ANSSI_LABEL="A VERIFIER" ;;
            SKIPPED)  ANSSI_LABEL="${C_GREY}IGNORE${C_RESET}" ;;
            EXCLUDED) ANSSI_LABEL="${C_GREY}EXCLU${C_RESET}" ;;
            *)        ANSSI_STATUS="NA"; ANSSI_LABEL="${C_GREY}N/A${C_RESET}" ;;
        esac
        printf '%s|%s|%s|%s|%s|%s\n' "${ANSSI_ID}" "${ANSSI_LVL}" "${ANSSI_STATUS}" "${ANSSI_TITLE}" "${ANSSI_CHAPTER_CUR}" "${ANSSI_DFULL}" >> "${ANSSI_RESULTS}"
        LogText "result: ${ANSSI_STATUS} - ${ANSSI_D}"
        if [ ${ANSSI_IN_SCOPE} -eq 1 -o ${OPT_ALL} -eq 1 ]; then
            if [ -n "${ANSSI_CHAPTER}" ]; then Out ""; Out "${C_BOLD}${ANSSI_CHAPTER}${C_RESET}"; ANSSI_CHAPTER=""; fi
            ANSSI_T=$(printf '%s' "${ANSSI_TITLE}" | cut -c1-54)
            Out "$(printf '  [%s] %-4s %-55s %s' "$(AnssiMarking ${ANSSI_LVL})" "${ANSSI_ID}" "${ANSSI_T}" "${ANSSI_LABEL}")"
            if [ -n "${ANSSI_D}" ]; then
                case "${ANSSI_STATUS}" in
                    FAIL|PARTIAL) ANSSI_SHOW=1 ;;
                    *) ANSSI_SHOW=${OPT_VERBOSE} ;;
                esac
                if [ ${ANSSI_SHOW} -eq 1 -a ${OPT_QUIET} -eq 0 ]; then
                    echo "${ANSSI_D}" | fold -s -w 100 | sed "s/^/                   ${C_GREY}/; s/\$/${C_RESET}/"
                fi
            fi
        fi
    }
#
#################################################################################
#
# Header
#
#################################################################################
#
    ANSSI_OSNAME=$(. /etc/os-release 2> /dev/null && echo "${PRETTY_NAME:-}")
    ANSSI_HOST=$(uname -n 2> /dev/null)
    ANSSI_DATE=$(date '+%Y-%m-%dT%H:%M:%S%z')
    Out "${C_BOLD}Audit de conformite ${ANSSI_GUIDE} - scoring MIRE${C_RESET}"
    Out "  Machine     : ${ANSSI_HOST} (${ANSSI_OSNAME:-Linux}, noyau ${ANSSI_KREL})"
    Out "  Date        : ${ANSSI_DATE}"
    Out "  Niveau vise : ${ANSSI_TARGET} - ${ANSSI_TARGET_NAME} ($(AnssiMarking ${ANSSI_TARGET}))"
    if [ -n "${ANSSI_CONTAINER}" ]; then
        Out "  ${C_YELLOW}Conteneur   : ${ANSSI_CONTAINER} - noyau, demarrage et materiel relevent de l'hote (N/A ici, a auditer sur l'hote)${C_RESET}"
    fi
    if [ ! "${MYID}" = "0" ]; then
        Out "  ${C_YELLOW}Attention   : execution sans root, de nombreux controles seront IGNORES${C_RESET}"
    fi
#
#################################################################################
#
# Checks (80 recommendations)
#
#################################################################################
#
    # @data: ANSSI_CMDLINE ANSSI_IS_ROOT
    ANSSI_ID=""; ANSSI_LVL=""; ANSSI_TITLE=""; ANSSI_DETAILS=""; ANSSI_IN_SCOPE=0
    ANSSI_OKC=0; ANSSI_BADC=0; ANSSI_BADLIST=""
    ANSSI_CMDLINE=" $(cat /proc/cmdline 2> /dev/null) "
    ANSSI_IS_ROOT=0; if [ "${MYID}" = "0" ]; then ANSSI_IS_ROOT=1; fi

    # @data: ANSSI_ARCH
    case $(uname -m 2> /dev/null) in
        x86_64|amd64)     ANSSI_ARCH="x86_64" ;;
        i386|i486|i586|i686) ANSSI_ARCH="i386" ;;
        aarch64|arm64)    ANSSI_ARCH="arm64" ;;
        arm*)             ANSSI_ARCH="arm" ;;
        *)                ANSSI_ARCH="other" ;;
    esac

    # @data: ANSSI_UID_MIN ANSSI_UID_MAX ANSSI_NOLOGIN_SHELLS
    # Accounts: UID range of system accounts
    ANSSI_UID_MIN=$(awk '$1=="UID_MIN" {print $2}' ${ROOTDIR}etc/login.defs 2> /dev/null | tail -n 1)
    ANSSI_UID_MAX=$(awk '$1=="UID_MAX" {print $2}' ${ROOTDIR}etc/login.defs 2> /dev/null | tail -n 1)
    ANSSI_UID_MIN=${ANSSI_UID_MIN:-1000}; ANSSI_UID_MAX=${ANSSI_UID_MAX:-60000}
    ANSSI_NOLOGIN_SHELLS="/usr/sbin/nologin /sbin/nologin /bin/false /usr/bin/false /bin/sync /usr/bin/sync /sbin/shutdown /usr/sbin/shutdown /sbin/halt /usr/sbin/halt /usr/bin/nologin /bin/nologin"
#
#########################################################################
#
# Helper functions
#
#########################################################################
#
    AnssiLevelNum() {
        case $1 in M) echo 1 ;; I) echo 2 ;; R) echo 3 ;; *) echo 4 ;; esac
    }

    # AnssiDetail <text>: adds an item to the details of the current check
    AnssiDetail() {
        if [ -z "${ANSSI_DETAILS}" ]; then ANSSI_DETAILS="$1"; else ANSSI_DETAILS="${ANSSI_DETAILS}; $1"; fi
    }

    # Status from the ANSSI_OKC / ANSSI_BADC counters
    AnssiStatusFromCounts() {
        if [ ${ANSSI_BADC} -eq 0 -a ${ANSSI_OKC} -gt 0 ]; then echo "OK"
        elif [ ${ANSSI_BADC} -eq 0 ]; then echo "MANUAL"
        elif [ ${ANSSI_OKC} -gt 0 ]; then echo "PARTIAL"
        else echo "FAIL"
        fi
    }

    AnssiBad() {
        ANSSI_BADC=$((ANSSI_BADC + 1))
        if [ -z "${ANSSI_BADLIST}" ]; then ANSSI_BADLIST="$1"; else ANSSI_BADLIST="${ANSSI_BADLIST}, $1"; fi
    }

    AnssiResetCounts() { ANSSI_OKC=0; ANSSI_BADC=0; ANSSI_BADLIST=""; }

    # Value applied at boot for a sysctl key (see ANSSI_SYSCTL_BOOT); returns 1 if no file sets it
    AnssiSysctlBoot() {
        echo "${ANSSI_SYSCTL_BOOT}" | awk -v k="$1" 'index($0, k "=") == 1 { v = substr($0, length(k) + 2); f = 1 } END { if (f) print v; exit !f }'
    }

    # AnssiSysctl "<key=value> <key>=value> ..." [runtime] (spaces in values encoded as _)
    # The value in force (/proc/sys) must match, and so must the value set for boot in
    # sysctl.d / sysctl.conf, unless "runtime" is given (setting applied otherwise).
    AnssiSysctl() {
        AnssiResetCounts
        for ANSSI_ITEM in $1; do
            case "${ANSSI_ITEM}" in
                *">="*) ANSSI_K="${ANSSI_ITEM%%>=*}"; ANSSI_V="${ANSSI_ITEM#*>=}"; ANSSI_OP="ge" ;;
                *)      ANSSI_K="${ANSSI_ITEM%%=*}";  ANSSI_V="${ANSSI_ITEM#*=}";  ANSSI_OP="eq" ;;
            esac
            ANSSI_V=$(echo "${ANSSI_V}" | tr '_' ' ')
            ANSSI_F="/proc/sys/$(echo "${ANSSI_K}" | tr '.' '/')"
            if [ ! -r "${ANSSI_F}" ]; then
                LogText "Result: sysctl ${ANSSI_K} not available on this kernel"
                continue
            fi
            ANSSI_CUR=$(tr -s '[:space:]' ' ' < "${ANSSI_F}" 2> /dev/null | sed 's/ *$//')
            ANSSI_MATCH=0
            if [ "${ANSSI_OP}" = "ge" ]; then
                if [ "${ANSSI_CUR}" -ge "${ANSSI_V}" ] 2> /dev/null; then ANSSI_MATCH=1; fi
            elif [ "${ANSSI_CUR}" = "${ANSSI_V}" ]; then
                ANSSI_MATCH=1
            fi
            if [ ${ANSSI_MATCH} -eq 0 ]; then
                AnssiBad "${ANSSI_K}=${ANSSI_CUR} (attendu ${ANSSI_V})"
                continue
            fi
            if [ "${2:-}" = "runtime" ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); continue; fi
            # Persistence: without it the setting is lost at the next reboot
            if ! ANSSI_BOOT=$(AnssiSysctlBoot "${ANSSI_K}"); then
                AnssiBad "${ANSSI_K}=${ANSSI_CUR} (non persiste au demarrage)"
                continue
            fi
            ANSSI_MATCH=0
            if [ "${ANSSI_OP}" = "ge" ]; then
                if [ "${ANSSI_BOOT}" -ge "${ANSSI_V}" ] 2> /dev/null; then ANSSI_MATCH=1; fi
            elif [ "${ANSSI_BOOT}" = "${ANSSI_V}" ]; then
                ANSSI_MATCH=1
            fi
            if [ ${ANSSI_MATCH} -eq 1 ]; then ANSSI_OKC=$((ANSSI_OKC + 1))
            else AnssiBad "${ANSSI_K}=${ANSSI_CUR} (valeur au demarrage : ${ANSSI_BOOT})"; fi
        done
    }

    # AnssiCmdlineHas "param=val|other": true if one of the parameters is on the kernel command line
    AnssiCmdlineHas() {
        for ANSSI_ALT in $(echo "$1" | tr '|' ' '); do
            case "${ANSSI_CMDLINE}" in *" ${ANSSI_ALT} "*) return 0 ;; esac
        done
        return 1
    }

    # Value of a kernel build option: y, m, n, value or absent
    AnssiKconfigGet() {
        if grep -q "^# CONFIG_$1 is not set" "${ANSSI_KCONFIG_FILE}" 2> /dev/null; then echo "n"; return; fi
        ANSSI_KV=$(grep "^CONFIG_$1=" "${ANSSI_KCONFIG_FILE}" 2> /dev/null | head -n 1 | cut -d= -f2- | tr -d '"')
        if [ -z "${ANSSI_KV}" ]; then echo "absent"; else echo "${ANSSI_KV}"; fi
    }

    # AnssiKconfig "NAME=y NAME|ALIAS=n NAME=value ..."
    # An option missing from the configuration (not supported by this version or
    # architecture) is not counted, unless "n" is expected (then compliant).
    AnssiKconfig() {
        AnssiResetCounts
        for ANSSI_ITEM in $1; do
            ANSSI_NAMES="${ANSSI_ITEM%%=*}"; ANSSI_EXP="${ANSSI_ITEM#*=}"
            ANSSI_FOUND="absent"; ANSSI_FNAME="${ANSSI_NAMES%%|*}"; ANSSI_MATCH=0
            for ANSSI_N in $(echo "${ANSSI_NAMES}" | tr '|' ' '); do
                ANSSI_KV=$(AnssiKconfigGet "${ANSSI_N}")
                if [ "${ANSSI_KV}" = "${ANSSI_EXP}" ]; then ANSSI_MATCH=1; ANSSI_FOUND="${ANSSI_KV}"; break; fi
                if [ "${ANSSI_FOUND}" = "absent" -a ! "${ANSSI_KV}" = "absent" ]; then ANSSI_FOUND="${ANSSI_KV}"; ANSSI_FNAME="${ANSSI_N}"; fi
            done
            if [ ${ANSSI_MATCH} -eq 1 ]; then
                ANSSI_OKC=$((ANSSI_OKC + 1))
            elif [ "${ANSSI_FOUND}" = "absent" ]; then
                if [ "${ANSSI_EXP}" = "n" ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); else LogText "Result: CONFIG_${ANSSI_FNAME} absent from kernel configuration"; fi
            else
                AnssiBad "CONFIG_${ANSSI_FNAME}=${ANSSI_FOUND} (attendu ${ANSSI_EXP})"
            fi
        done
    }

    # File contents (without comments or empty lines)
    AnssiConf() {
        cat "$@" 2> /dev/null | sed -e 's/^[[:space:]]*//' -e '/^#/d' -e '/^;/d' -e '/^$/d'
    }

    # Octal mode of a file & forbidden mask: true if no forbidden bit is set
    AnssiModeOk() {
        ANSSI_MODE=$(stat -L -c '%a' "$1" 2> /dev/null)
        if [ -z "${ANSSI_MODE}" ]; then return 0; fi
        if [ $(( 0${ANSSI_MODE} & $2 )) -eq 0 ]; then return 0; fi
        return 1
    }

    # AnssiPerm <file> <forbidden mask> <owners> <allowed groups or "*">
    AnssiPerm() {
        if [ ! -e "$1" ]; then return; fi
        ANSSI_ST=$(stat -L -c '%a %U %G' "$1" 2> /dev/null)
        ANSSI_PM=$(echo "${ANSSI_ST}" | awk '{print $1}'); ANSSI_PU=$(echo "${ANSSI_ST}" | awk '{print $2}'); ANSSI_PG=$(echo "${ANSSI_ST}" | awk '{print $3}')
        ANSSI_POK=1
        if [ $(( 0${ANSSI_PM} & $2 )) -ne 0 ]; then ANSSI_POK=0; fi
        case " $3 " in *" ${ANSSI_PU} "*) ;; *) ANSSI_POK=0 ;; esac
        if [ ! "$4" = "*" ]; then case " $4 " in *" ${ANSSI_PG} "*) ;; *) ANSSI_POK=0 ;; esac; fi
        if [ ${ANSSI_POK} -eq 1 ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "$1 (${ANSSI_PM} ${ANSSI_PU}:${ANSSI_PG})"; fi
    }

    # @data: ANSSI_PKGMGR
    # System package manager (database present, not just the tool)
    ANSSI_PKGMGR=""
    if [ -f ${ROOTDIR}etc/debian_version -a -f ${ROOTDIR}var/lib/dpkg/status ] && command -v dpkg-query > /dev/null 2>&1; then ANSSI_PKGMGR="dpkg"
    elif [ -d ${ROOTDIR}var/lib/pacman/local ] && command -v pacman > /dev/null 2>&1; then ANSSI_PKGMGR="pacman"
    elif [ -f ${ROOTDIR}lib/apk/db/installed ] && command -v apk > /dev/null 2>&1; then ANSSI_PKGMGR="apk"
    elif command -v rpm > /dev/null 2>&1 && rpm -qf /etc/passwd > /dev/null 2>&1; then ANSSI_PKGMGR="rpm"
    fi

    # Does the file belong to a package? (0 = yes, 1 = no, 2 = cannot tell)
    AnssiPkgOwns() {
        case "${ANSSI_PKGMGR}" in
            dpkg)
                dpkg -S "$1" > /dev/null 2>&1 && return 0
                case "$1" in /usr/*) dpkg -S "${1#/usr}" > /dev/null 2>&1 && return 0 ;; esac
                return 1
            ;;
            rpm)    rpm -qf "$1" > /dev/null 2>&1 && return 0; return 1 ;;
            pacman) pacman -Qqo "$1" > /dev/null 2>&1 && return 0; return 1 ;;
            apk)    apk info -W "$1" 2> /dev/null | grep -q "owned by" && return 0; return 1 ;;
        esac
        return 2
    }

    AnssiHasPkgManager() {
        if [ -n "${ANSSI_PKGMGR}" ]; then return 0; fi
        return 1
    }

    # Is the service active? (systemd or process)
    AnssiServiceActive() {
        if [ -n "${SYSTEMCTLBINARY:-}" -a ${HAS_SYSTEMD:-0} -eq 1 ]; then
            if ${SYSTEMCTLBINARY} is-active --quiet "$1" 2> /dev/null; then return 0; fi
        fi
        if [ $# -ge 2 ]; then
            if IsRunning "$2"; then return 0; fi
        fi
        return 1
    }

    AnssiUnitEnabled() {
        if [ -n "${SYSTEMCTLBINARY:-}" ]; then
            ${SYSTEMCTLBINARY} is-enabled --quiet "$1" 2> /dev/null && return 0
        fi
        return 1
    }

    # @data: ANSSI_UEFI ANSSI_SB
    # UEFI boot / Secure Boot state
    ANSSI_UEFI=0; ANSSI_SB="unknown"
    if [ -d /sys/firmware/efi ]; then
        ANSSI_UEFI=1
        ANSSI_F=$(ls /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c 2> /dev/null | head -n 1)
        if [ -n "${ANSSI_F}" -a -r "${ANSSI_F}" ]; then
            ANSSI_V=$(od -An -t u1 -j 4 -N 1 "${ANSSI_F}" 2> /dev/null | tr -d ' ')
            if [ "${ANSSI_V}" = "1" ]; then ANSSI_SB="enabled"; else ANSSI_SB="disabled"; fi
        elif command -v mokutil > /dev/null 2>&1; then
            if mokutil --sb-state 2> /dev/null | grep -qi "SecureBoot enabled"; then ANSSI_SB="enabled"; else ANSSI_SB="disabled"; fi
        fi
    fi

    # @data: ANSSI_SELINUX ANSSI_SELINUX_ENFORCING ANSSI_APPARMOR ANSSI_APPARMOR_AVAILABLE
    # LSM state
    ANSSI_SELINUX=0; ANSSI_SELINUX_ENFORCING=0; ANSSI_APPARMOR=0; ANSSI_APPARMOR_AVAILABLE=0
    if [ -r /sys/fs/selinux/enforce ]; then
        ANSSI_SELINUX=1
        if [ "$(cat /sys/fs/selinux/enforce 2> /dev/null)" = "1" ]; then ANSSI_SELINUX_ENFORCING=1; fi
    fi
    if [ -d /sys/module/apparmor ]; then
        ANSSI_APPARMOR_AVAILABLE=1
        if [ "$(cat /sys/module/apparmor/parameters/enabled 2> /dev/null)" = "Y" ]; then ANSSI_APPARMOR=1; fi
    fi

    # @data: ANSSI_SUDO_BIN ANSSI_SUDOERS
    # sudoers content (joined lines, without comments)
    ANSSI_SUDO_BIN=$(command -v sudo 2> /dev/null)
    ANSSI_SUDOERS=""
    if [ -n "${ANSSI_SUDO_BIN}" -a -r ${ROOTDIR}etc/sudoers ]; then
        ANSSI_SUDOERS=$(cat ${ROOTDIR}etc/sudoers ${ROOTDIR}etc/sudoers.d/* 2> /dev/null | \
            awk '{ if (sub(/\\$/, "")) { buf = buf $0 " "; next } print buf $0; buf = "" }' | \
            sed -e 's/^[[:space:]]*//' | grep -v -E '^(#|@include|$)' | sed 's/[[:space:]]#.*$//')
    fi
    # @data: ANSSI_SUDO_RULES
    # sudo rules (excluding Defaults and aliases)
    ANSSI_SUDO_RULES=$(echo "${ANSSI_SUDOERS}" | grep -v -E '^(Defaults|User_Alias|Runas_Alias|Host_Alias|Cmnd_Alias|Cmd_Alias)' | grep "=" )

    # @data: ANSSI_PAM
    # PAM configuration
    ANSSI_PAM=$(AnssiConf ${ROOTDIR}etc/pam.d/* ${ROOTDIR}etc/pam.conf)

    # @data: ANSSI_LISTEN ANSSI_LISTEN_EXT ANSSI_LISTEN_WILD
    # Listening services: "proto address:port process"
    ANSSI_LISTEN=""
    if [ -n "${SSBINARY:-}" ]; then
        # ss shows the kernel process name, cut to 15 characters (systemd-resolve): the full name
        # is taken from /proc/PID/exe when it extends the truncated one
        ANSSI_LISTEN=$(${SSBINARY} -tulnp 2> /dev/null | awk 'NR>1 { p=$7; pid=""; if (match(p, /pid=[0-9]+/)) pid=substr(p, RSTART+4, RLENGTH-4); sub(/^users:\(\("/, "", p); sub(/".*/, "", p); if (p=="") p="?"; print $1, $5, p, pid }' | \
            while read -r ANSSI_LP ANSSI_LA ANSSI_LN ANSSI_LPID; do
                if [ ${#ANSSI_LN} -ge 15 ] && [ -n "${ANSSI_LPID}" ]; then
                    ANSSI_LX=$(readlink /proc/${ANSSI_LPID}/exe 2> /dev/null); ANSSI_LX="${ANSSI_LX% (deleted)}"; ANSSI_LX="${ANSSI_LX##*/}"
                    case "${ANSSI_LX}" in "${ANSSI_LN}"?*) ANSSI_LN="${ANSSI_LX}" ;; esac
                fi
                echo "${ANSSI_LP} ${ANSSI_LA} ${ANSSI_LN}"
            done)
    fi
    # UDP sockets in the ephemeral range are clients (browser, resolver...), not services
    ANSSI_EPH_MIN=$(awk '{ print $1 }' /proc/sys/net/ipv4/ip_local_port_range 2> /dev/null); ANSSI_EPH_MIN=${ANSSI_EPH_MIN:-32768}
    ANSSI_LISTEN=$(echo "${ANSSI_LISTEN}" | awk -v e=${ANSSI_EPH_MIN} 'NF>0 { n=split($2, a, ":"); if ($1=="udp" && a[n]+0 >= e) next; print }')
    ANSSI_LISTEN_EXT=$(echo "${ANSSI_LISTEN}" | awk '$2 !~ /^(127\.|\[::1\]|::1)/ && $2 !~ /%lo:/ && NF>0')
    ANSSI_LISTEN_WILD=$(echo "${ANSSI_LISTEN_EXT}" | awk '$2 ~ /^(0\.0\.0\.0|\*|\[::\]|::):/')

    # Walk of the local file systems (R53, R54, R56, R57), done on demand
    ANSSI_FSSCAN_DONE=0
    ANSSI_NOOWNER_N=0; ANSSI_NOOWNER=""; ANSSI_WWNOSTICKY_N=0; ANSSI_WWNOSTICKY=""
    ANSSI_WWNONROOT_N=0; ANSSI_WWNONROOT=""; ANSSI_SUID_N=0; ANSSI_SUID=""; ANSSI_SUIDROOT_N=0; ANSSI_SUIDROOT=""
    AnssiFsScan() {
        if [ ${ANSSI_FSSCAN_DONE} -eq 1 ]; then return; fi
        ANSSI_FSSCAN_DONE=1
        CreateTempFile; ANSSI_FSSCAN_FILE="${TEMP_FILE}"
        # Known accounts and groups (a single NSS enumeration)
        CreateTempFile; ANSSI_IDS_FILE="${TEMP_FILE}"
        { getent passwd 2> /dev/null || cat ${ROOTDIR}etc/passwd; } | awk -F: '{ print "u " $3 }' > "${ANSSI_IDS_FILE}"
        { getent group 2> /dev/null || cat ${ROOTDIR}etc/group; } | awk -F: '{ print "g " $3 }' >> "${ANSSI_IDS_FILE}"
        # /home excluded by default: user data (containers, images, extracted rootfs...)
        ANSSI_HOME_PRUNE="/home"; if [ "${ANSSI_SCAN_HOME:-0}" = "1" -o -n "${ANSSI_SCAN_PATHS:-}" ]; then ANSSI_HOME_PRUNE="/nonexistent-anssi-prune"; fi
        LogText "fs scan: /home included=${ANSSI_SCAN_HOME:-0}"
        # Progress: a single line rewritten in place on a terminal (stderr), erased once the walk is done
        ANSSI_PROGRESS=0; if [ ${OPT_QUIET} -eq 0 ] && [ -t 2 ]; then ANSSI_PROGRESS=1; fi
        ANSSI_HOME_NOTE=""; if [ "${ANSSI_HOME_PRUNE}" = "/home" ]; then ANSSI_HOME_NOTE=", hors /home"; fi
        ANSSI_GNUFIND=0
        if ${FINDBINARY} --version 2> /dev/null | grep -q "GNU"; then ANSSI_GNUFIND=1; fi
        # ANSSI_SCAN_PATHS restricts the walk (e.g. "/ /var /tmp"), otherwise all local FS
        if [ -n "${ANSSI_SCAN_PATHS:-}" ]; then
            echo "${ANSSI_SCAN_PATHS}" | tr ' ' '\n'
        else
            awk -v h="${ANSSI_SCAN_HOME:-0}" '$3 ~ /^(ext[234]|xfs|btrfs|zfs|f2fs|jfs|reiserfs|bcachefs|tmpfs)$/ && (h == 1 || $2 !~ /^\/home(\/|$)/) && $2 !~ /(^\/run\/(credentials|user)\/|\/\.snapshots)/ { print $2 }' /proc/mounts 2> /dev/null
        fi | sort -u | \
        while read -r ANSSI_MP; do
            if [ -z "${ANSSI_MP}" ]; then continue; fi
            ANSSI_MP=$(printf '%b' "${ANSSI_MP}")
            # Progress on stderr (does not pollute a JSON export on stdout)
            if [ ${ANSSI_PROGRESS} -eq 1 ]; then printf '\r\033[K%s  Parcours du disque (R53/R54/R56/R57%s) : %s%s' "${C_GREY}" "${ANSSI_HOME_NOTE}" "${ANSSI_MP}" "${C_RESET}" >&2; fi
            ANSSI_T0=$(date +%s)
            # Exclusions: snapshots (system copies), container stores (shifted UIDs)
            if [ ${ANSSI_GNUFIND} -eq 1 ]; then
                # GNU find: numeric UID/GID (no NSS lookup per file, very costly on the
                # unknown container UIDs), filtered in one awk pass against the account list
                ${FINDBINARY} "${ANSSI_MP}" -xdev \( -path /proc -o -path /sys -o -path /var/lib/docker -o -path /var/lib/containers -o -path /var/lib/lxc \
                    -o -path /var/lib/containerd -o -path /var/lib/machines -o -path /var/lib/lxd -o -path /var/lib/incus -o -path /var/lib/waydroid \
                    -o -path /run/user -o -path "${ANSSI_HOME_PRUNE}" -o -name .snapshots -o -path '*/.local/share/containers' \) -prune -o \
                    ! -type l -printf '%y|%m|%U|%G|%p\n' 2> /dev/null | \
                awk -F'|' -v ids="${ANSSI_IDS_FILE}" '
                    BEGIN { while ((getline l < ids) > 0) { split(l, a, " "); if (a[1] == "u") u[a[2]] = 1; else g[a[2]] = 1 } }
                    {
                        m = $2; o = substr(m, length(m), 1); s = (length(m) == 4) ? substr(m, 1, 1) + 0 : 0
                        nu = !($3 in u); ng = !($4 in g)
                        ww = ($1 == "d" && o ~ /[2367]/); sp = ($1 == "f" && s >= 2)
                        if (nu || ng || ww || sp) {
                            t = ($1 == "d") ? "directory" : (($1 == "f") ? "regular file" : "other")
                            p = $0; sub(/^[^|]*\|[^|]*\|[^|]*\|[^|]*\|/, "", p)
                            print t "|" m "|" $3 "|" (nu ? "UNKNOWN" : $3) "|" (ng ? "UNKNOWN" : $4) "|" p
                        }
                    }' >> "${ANSSI_FSSCAN_FILE}"
            else
                ${FINDBINARY} "${ANSSI_MP}" -xdev \( -path /proc -o -path /sys -o -path /var/lib/docker -o -path /var/lib/containers -o -path /var/lib/lxc \
                    -o -path /var/lib/containerd -o -path /var/lib/machines -o -path /var/lib/lxd -o -path /var/lib/incus -o -path /var/lib/waydroid \
                    -o -path /run/user -o -path "${ANSSI_HOME_PRUNE}" -o -name .snapshots -o -path '*/.local/share/containers' \) -prune -o \
                    ! -type l \( -nouser -o -nogroup -o \( -type d -perm -0002 \) -o \( -type f \( -perm -4000 -o -perm -2000 \) \) \) \
                    -exec stat -c '%F|%a|%u|%U|%G|%n' {} + 2> /dev/null >> "${ANSSI_FSSCAN_FILE}"
            fi
            LogText "fs scan: ${ANSSI_MP} done in $(( $(date +%s) - ANSSI_T0 ))s"
        done
        if [ ${ANSSI_PROGRESS} -eq 1 ]; then printf '\r\033[K' >&2; fi
        sort -u -o "${ANSSI_FSSCAN_FILE}" "${ANSSI_FSSCAN_FILE}" 2> /dev/null
        ANSSI_NOOWNER_N=$(awk -F'|' '$4=="UNKNOWN" || $5=="UNKNOWN"' "${ANSSI_FSSCAN_FILE}" | wc -l | tr -d ' ')
        ANSSI_NOOWNER=$(awk -F'|' '$4=="UNKNOWN" || $5=="UNKNOWN" { print " " $6 }' "${ANSSI_FSSCAN_FILE}" | head -n 10 | tr -d '\n')
        # Only directories and files with special rights (4-digit mode) are analysed next
        awk -F'|' '$1=="directory" || length($2)==4' "${ANSSI_FSSCAN_FILE}" > "${ANSSI_FSSCAN_FILE}.sel" 2> /dev/null
        TEMP_FILES="${TEMP_FILES} ${ANSSI_FSSCAN_FILE}.sel"
        while IFS='|' read -r ANSSI_FT ANSSI_FM ANSSI_FUID ANSSI_FU ANSSI_FG ANSSI_FP; do
            case "${ANSSI_FT}" in
                directory)
                    if [ $(( 0${ANSSI_FM} & 02 )) -ne 0 ]; then
                        if [ $(( 0${ANSSI_FM} & 01000 )) -eq 0 ]; then
                            ANSSI_WWNOSTICKY_N=$((ANSSI_WWNOSTICKY_N + 1))
                            if [ ${ANSSI_WWNOSTICKY_N} -le 10 ]; then ANSSI_WWNOSTICKY="${ANSSI_WWNOSTICKY} ${ANSSI_FP}"; fi
                        fi
                        if [ ! "${ANSSI_FUID}" = "0" ]; then
                            ANSSI_WWNONROOT_N=$((ANSSI_WWNONROOT_N + 1))
                            if [ ${ANSSI_WWNONROOT_N} -le 10 ]; then ANSSI_WWNONROOT="${ANSSI_WWNONROOT} ${ANSSI_FP}"; fi
                        fi
                    fi
                ;;
                regular*)
                    if [ $(( 0${ANSSI_FM} & 06000 )) -ne 0 ]; then
                        ANSSI_SUID_N=$((ANSSI_SUID_N + 1)); ANSSI_SUID="${ANSSI_SUID} ${ANSSI_FP}"
                        # setuid root = setuid bit and owner root; setgid root = setgid bit and group root
                        # (setgid shadow, _ssh... does not grant root privileges)
                        if { [ $(( 0${ANSSI_FM} & 04000 )) -ne 0 ] && [ "${ANSSI_FUID}" = "0" ]; } || \
                           { [ $(( 0${ANSSI_FM} & 02000 )) -ne 0 ] && [ "${ANSSI_FG}" = "0" -o "${ANSSI_FG}" = "root" ]; }; then
                            ANSSI_SUIDROOT_N=$((ANSSI_SUIDROOT_N + 1)); ANSSI_SUIDROOT="${ANSSI_SUIDROOT} ${ANSSI_FP}"
                        fi
                    fi
                ;;
            esac
        done < "${ANSSI_FSSCAN_FILE}.sel"
        LogText "Result: filesystem scan done (no owner: ${ANSSI_NOOWNER_N}, world-writable dirs without sticky bit: ${ANSSI_WWNOSTICKY_N}, setuid/setgid files: ${ANSSI_SUID_N})"
    }

    # Security of LDAP access (sssd, nslcd, pam_ldap)
    AnssiLdapCheck() {
        ANSSI_LDAP_BAD=""; ANSSI_LDAP_SEEN=0
        ANSSI_F="${ROOTDIR}etc/sssd/sssd.conf"
        if [ -f "${ANSSI_F}" ]; then
            ANSSI_LDAP_SEEN=1
            ANSSI_C=$(AnssiConf "${ANSSI_F}")
            if echo "${ANSSI_C}" | grep -Eiq '^ldap_tls_reqcert[[:space:]]*=[[:space:]]*(never|allow)'; then ANSSI_LDAP_BAD="${ANSSI_LDAP_BAD} sssd:ldap_tls_reqcert-faible"; fi
            if echo "${ANSSI_C}" | grep -Eiq '^ldap_uri[[:space:]]*=.*ldap://' && ! echo "${ANSSI_C}" | grep -Eiq '^ldap_id_use_start_tls[[:space:]]*=[[:space:]]*true'; then ANSSI_LDAP_BAD="${ANSSI_LDAP_BAD} sssd:ldap://-sans-StartTLS"; fi
        fi
        for ANSSI_F in ${ROOTDIR}etc/nslcd.conf ${ROOTDIR}etc/ldap.conf ${ROOTDIR}etc/pam_ldap.conf ${ROOTDIR}etc/libnss-ldap.conf; do
            if [ -f "${ANSSI_F}" ]; then
                ANSSI_C=$(AnssiConf "${ANSSI_F}")
                if ! echo "${ANSSI_C}" | grep -Eiq '^(uri|host)[[:space:]]'; then continue; fi
                ANSSI_LDAP_SEEN=1
                if echo "${ANSSI_C}" | grep -Eiq '^(uri|host)[[:space:]].*ldap://' && ! echo "${ANSSI_C}" | grep -Eiq '^ssl[[:space:]]+(start_tls|on|yes)'; then ANSSI_LDAP_BAD="${ANSSI_LDAP_BAD} ${ANSSI_F}:ldap://-sans-TLS"; fi
                if echo "${ANSSI_C}" | grep -Eiq '^(tls_reqcert[[:space:]]+(never|allow)|tls_checkpeer[[:space:]]+(no|false))'; then ANSSI_LDAP_BAD="${ANSSI_LDAP_BAD} ${ANSSI_F}:certificat-serveur-non-verifie"; fi
            fi
        done
    }

    # @data: ANSSI_SYSCTL_BOOT
    # sysctl values applied at boot (systemd-sysctl, sysctl --system): *.conf files of the sysctl.d
    # directories sorted by name (a name in /etc hides the same name in /run and /usr/lib), then
    # /etc/sysctl.conf; the last assignment of a key wins. Result: one "key=value" line per key.
    ANSSI_SYSCTL_FILES=$(for ANSSI_D in etc/sysctl.d run/sysctl.d usr/local/lib/sysctl.d usr/lib/sysctl.d lib/sysctl.d; do ls -d ${ROOTDIR}${ANSSI_D}/*.conf 2> /dev/null; done | awk -F/ '!seen[$NF]++ { print $NF " " $0 }' | sort | cut -d' ' -f2)
    ANSSI_SYSCTL_BOOT=$(AnssiConf ${ANSSI_SYSCTL_FILES} ${ROOTDIR}etc/sysctl.conf | awk 'index($0, "=") > 1 {
            k = substr($0, 1, index($0, "=") - 1); v = substr($0, index($0, "=") + 1)
            sub(/^-/, "", k); gsub(/[[:space:]]+$/, "", k); gsub(/\//, ".", k); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); gsub(/[[:space:]]+/, " ", v)
            if (!(k in val)) key[++n] = k
            val[k] = v
        } END { for (i = 1; i <= n; i++) print key[i] "=" val[key[i]] }')

    # @data: ANSSI_NSS_PASSWD
    ANSSI_NSS_PASSWD=$(awk -F: '$1 ~ /^(passwd|group|shadow)$/ { print $2 }' ${ROOTDIR}etc/nsswitch.conf 2> /dev/null | tr '\n' ' ')
    # "sss" is declared by authselect even when SSSD is not configured: local databases only in that case
    ANSSI_SSSD=0
    for ANSSI_F in ${ROOTDIR}etc/sssd/sssd.conf ${ROOTDIR}etc/sssd/conf.d/*.conf; do if [ -e "${ANSSI_F}" ]; then ANSSI_SSSD=1; fi; done
    if [ ${ANSSI_SSSD} -eq 0 ]; then ANSSI_NSS_PASSWD=$(echo " ${ANSSI_NSS_PASSWD} " | sed -e 's/ sss / /g' -e 's/ sss / /g'); fi
#
#########################################################################
#
#
#########################################################################
#
# Chapter 4 - Hardware configuration
#
#########################################################################
#
    AnssiChapter "4. Configuration materielle"

    if AnssiBegin R1 R L NO "Choisir et configurer son materiel"; then
        AnssiEnd MANUAL "Appliquer la note ANSSI 'Recommandations de configuration materielle de postes clients et serveurs x86'"
    fi

    if AnssiBegin R2 I L NO "Configurer le BIOS/UEFI"; then
        AnssiEnd MANUAL "Configuration BIOS/UEFI non verifiable depuis le systeme (mot de passe, peripheriques de demarrage...)"
    fi

    if AnssiBegin R3 I L NO "Activer le demarrage securise UEFI"; then
        if [ ${ANSSI_UEFI} -eq 0 ]; then
            AnssiEnd FAIL "Systeme demarre en mode BIOS (legacy) : pas de Secure Boot"
        elif [ "${ANSSI_SB}" = "enabled" ]; then
            AnssiEnd OK "Secure Boot actif"
        elif [ "${ANSSI_SB}" = "disabled" ]; then
            AnssiEnd FAIL "Secure Boot desactive"
        else
            AnssiEnd MANUAL "Etat du Secure Boot indeterminable (installer mokutil)"
        fi
    fi

    if AnssiBegin R4 E L NO "Remplacer les cles prechargees"; then
        if [ ! "${ANSSI_SB}" = "enabled" ]; then
            AnssiEnd FAIL "Secure Boot inactif"
        elif command -v mokutil > /dev/null 2>&1; then
            if mokutil --db 2> /dev/null | grep -qi "Microsoft"; then
                AnssiEnd FAIL "Des cles Microsoft prechargees sont presentes dans la base db UEFI"
            else
                AnssiEnd MANUAL "Aucune cle Microsoft dans db : verifier que les cles sont propres a l'organisation"
            fi
        else
            AnssiEnd MANUAL "mokutil absent : verifier le contenu des variables PK/KEK/db"
        fi
    fi
#
#########################################################################
#
# Chapter 5 - Linux kernel configuration
#
#########################################################################
#
    AnssiChapter "5. Configuration du noyau Linux"

    if AnssiBegin R5 I L YES "Mot de passe du chargeur de demarrage"; then
        ANSSI_GRUBFILES=$(ls ${ROOTDIR}boot/grub/grub.cfg ${ROOTDIR}boot/grub2/grub.cfg ${ROOTDIR}boot/grub2/user.cfg ${ROOTDIR}boot/grub/user.cfg ${ROOTDIR}boot/efi/EFI/*/grub.cfg ${ROOTDIR}boot/efi/EFI/*/user.cfg 2> /dev/null)
        ANSSI_LOADERCONF=$(ls ${ROOTDIR}boot/loader/loader.conf ${ROOTDIR}efi/loader/loader.conf ${ROOTDIR}boot/efi/loader/loader.conf 2> /dev/null | head -n 1)
        if [ -n "${ANSSI_GRUBFILES}" ]; then
            # RHEL-like grub.cfg always contains the template line "password_pbkdf2 root ${GRUB2_PASSWORD}":
            # it only counts if GRUB2_PASSWORD is actually set (user.cfg, written by grub2-setpassword)
            if AnssiConf ${ANSSI_GRUBFILES} | grep -E '^(password_pbkdf2|password)[[:space:]]' | grep -Ev '\$\{?GRUB2_PASSWORD' | grep -q . || \
               AnssiConf ${ANSSI_GRUBFILES} | grep -Eq '^GRUB2_PASSWORD=.'; then
                AnssiEnd OK "Mot de passe GRUB defini"
            else
                AnssiEnd FAIL "Aucun mot de passe GRUB defini (password_pbkdf2, ou GRUB2_PASSWORD dans user.cfg) : ${ANSSI_GRUBFILES}"
            fi
        elif [ -e /sys/firmware/efi/efivars/LoaderInfo-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f -o -n "${ANSSI_LOADERCONF}" ]; then
            # systemd-boot (LoaderInfo is published only by systemd-boot): 'editor' defaults to yes
            if [ -n "${ANSSI_LOADERCONF}" ] && AnssiConf "${ANSSI_LOADERCONF}" | grep -Eiq '^editor[[:space:]]+(no|0|false|off)'; then
                AnssiEnd OK "systemd-boot sans mot de passe possible, mais edition de la ligne de commande desactivee (editor no)"
            else
                AnssiEnd FAIL "systemd-boot : edition des options autorisee (ajouter 'editor no' dans loader.conf)"
            fi
        elif [ -e /sys/firmware/efi/efivars/StubInfo-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f ]; then
            # UKI started directly by the firmware: no menu and no command line editor
            if [ "${ANSSI_SB}" = "enabled" ]; then
                AnssiEnd OK "Demarrage direct d'une UKI sous Secure Boot : pas de chargeur a proteger, ligne de commande integree et signee (menu du firmware : voir R2)"
            else
                AnssiEnd FAIL "UKI lancee sans Secure Boot : la ligne de commande peut etre remplacee depuis le firmware"
            fi
        else
            AnssiEnd MANUAL "Chargeur de demarrage non identifie (ni GRUB, ni systemd-boot, ni UKI)"
        fi
    fi

    if AnssiBegin R6 E L NO "Proteger la ligne de commande du noyau et l'initramfs"; then
        if [ ! "${ANSSI_SB}" = "enabled" ]; then
            AnssiEnd FAIL "Secure Boot inactif : ligne de commande et initramfs non verifies"
        elif ls /sys/firmware/efi/efivars/StubInfo-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f > /dev/null 2>&1; then
            AnssiEnd OK "Demarrage via une Unified Kernel Image (systemd-stub) sous Secure Boot"
        else
            AnssiEnd FAIL "Pas d'Unified Kernel Image detectee : la ligne de commande et l'initramfs ne sont pas signes"
        fi
    fi

    if AnssiBegin R7 R L NO "Activer l'IOMMU"; then
        ANSSI_IOMMU_N=$(ls /sys/class/iommu 2> /dev/null | wc -l | tr -d ' ')
        if AnssiCmdlineHas "iommu=force"; then
            AnssiEnd OK "iommu=force present (${ANSSI_IOMMU_N} IOMMU actives)"
        else
            AnssiEnd FAIL "Directive iommu=force absente de la ligne de commande du noyau (${ANSSI_IOMMU_N} IOMMU actives)"
        fi
    fi

    if AnssiBegin R8 I L NO "Options de configuration de la memoire"; then
        ANSSI_LIST="page_poison=on slab_nomerge|slab_nomerge=yes slub_debug=FZP page_alloc.shuffle=1 rng_core.default_quality=500"
        if [ "${ANSSI_ARCH}" = "x86_64" -o "${ANSSI_ARCH}" = "i386" ]; then
            ANSSI_LIST="${ANSSI_LIST} pti=on spec_store_bypass_disable=seccomp spectre_v2=on mds=full,nosmt mce=0"
            # l1tf=full,force is only needed if the system is a hypervisor
            if [ -e /dev/kvm ]; then ANSSI_LIST="${ANSSI_LIST} l1tf=full,force"; fi
        fi
        AnssiResetCounts
        for ANSSI_P in ${ANSSI_LIST}; do
            if AnssiCmdlineHas "${ANSSI_P}"; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "${ANSSI_P%%|*}"; fi
        done
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_OKC} parametre(s) present(s); manquant(s) : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R9 I L NO "Options de configuration du noyau (sysctl)"; then
        AnssiSysctl "kernel.dmesg_restrict=1 kernel.kptr_restrict=2 kernel.perf_cpu_time_max_percent=1 kernel.perf_event_max_sample_rate=1 kernel.perf_event_paranoid>=2 kernel.randomize_va_space=2 kernel.sysrq=0 kernel.unprivileged_bpf_disabled=1 kernel.panic_on_oops=1"
        AnssiEnd $(AnssiStatusFromCounts) "non conforme(s) : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R10 R L NO "Desactiver le chargement des modules noyau"; then
        # Set at the end of boot by a dedicated unit (a sysctl.d file would block modules needed later in boot)
        AnssiSysctl "kernel.modules_disabled=1" runtime
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_BADLIST:-kernel.modules_disabled=1}"
    fi

    if AnssiBegin R11 I L NO "Activer et configurer le LSM Yama"; then
        if [ -r /proc/sys/kernel/yama/ptrace_scope ]; then
            AnssiSysctl "kernel.yama.ptrace_scope>=1"
            AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_BADLIST:-kernel.yama.ptrace_scope=$(cat /proc/sys/kernel/yama/ptrace_scope 2> /dev/null)}"
        else
            AnssiEnd FAIL "LSM Yama non charge (kernel.yama.ptrace_scope absent)"
        fi
    fi

    if AnssiBegin R12 I L NO "Options de configuration du reseau IPv4"; then
        # net.ipv4.* is per network namespace (set by the container itself); bpf_jit_harden is global (host)
        ANSSI_BPFJIT="net.core.bpf_jit_harden=2"; if [ -n "${ANSSI_CONTAINER}" ]; then ANSSI_BPFJIT=""; fi
        AnssiSysctl "${ANSSI_BPFJIT} net.ipv4.ip_forward=0 net.ipv4.conf.all.accept_local=0 \
            net.ipv4.conf.all.accept_redirects=0 net.ipv4.conf.default.accept_redirects=0 \
            net.ipv4.conf.all.secure_redirects=0 net.ipv4.conf.default.secure_redirects=0 \
            net.ipv4.conf.all.shared_media=0 net.ipv4.conf.default.shared_media=0 \
            net.ipv4.conf.all.accept_source_route=0 net.ipv4.conf.default.accept_source_route=0 \
            net.ipv4.conf.all.arp_filter=1 net.ipv4.conf.all.arp_ignore=2 net.ipv4.conf.all.route_localnet=0 \
            net.ipv4.conf.all.drop_gratuitous_arp=1 net.ipv4.conf.default.rp_filter=1 net.ipv4.conf.all.rp_filter=1 \
            net.ipv4.conf.default.send_redirects=0 net.ipv4.conf.all.send_redirects=0 \
            net.ipv4.icmp_ignore_bogus_error_responses=1 net.ipv4.ip_local_port_range=32768_65535 \
            net.ipv4.tcp_rfc1337=1 net.ipv4.tcp_syncookies=1"
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_OKC} conforme(s); non conforme(s) : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R13 I L NO "Desactiver le plan IPv6"; then
        if [ ! -d /proc/sys/net/ipv6 ] || AnssiCmdlineHas "ipv6.disable=1"; then
            AnssiEnd OK "Pile IPv6 desactivee"
        else
            AnssiSysctl "net.ipv6.conf.default.disable_ipv6=1 net.ipv6.conf.all.disable_ipv6=1" runtime
            if [ ${ANSSI_BADC} -eq 0 -a -n "${ANSSI_CONTAINER}" ]; then
                # The kernel command line is the host's: disabling IPv6 in the container's namespace is what it controls
                AnssiEnd OK "IPv6 desactive dans l'espace reseau du conteneur"
            elif [ ${ANSSI_BADC} -eq 0 ]; then
                AnssiEnd PARTIAL "IPv6 desactive par sysctl mais ipv6.disable=1 absent de la ligne de commande du noyau"
            elif ip -6 addr show scope global 2> /dev/null | grep -q inet6; then
                AnssiEnd MANUAL "IPv6 utilise (adresses globales configurees) : le plan IPv6 doit etre securise comme IPv4"
            else
                AnssiEnd FAIL "IPv6 actif sans adresse globale : desactiver la pile s'il n'est pas utilise"
            fi
        fi
    fi

    if AnssiBegin R14 I L NO "Options de configuration des systemes de fichiers"; then
        AnssiSysctl "fs.suid_dumpable=0 fs.protected_fifos=2 fs.protected_regular=2 fs.protected_symlinks=1 fs.protected_hardlinks=1"
        AnssiEnd $(AnssiStatusFromCounts) "non conforme(s) : ${ANSSI_BADLIST:-aucun}"
    fi

    # R15 to R27: kernel build options
    # Fields: ID | architecture | title | options | additional x86 options
    while IFS=';' read -r ANSSI_KID ANSSI_KARCH ANSSI_KTITLE ANSSI_KLIST ANSSI_KX86 <&3; do
        if [ -z "${ANSSI_KID}" ]; then continue; fi
        if AnssiBegin ${ANSSI_KID} E L NO "${ANSSI_KTITLE}"; then
            if [ ! "${ANSSI_KARCH}" = "all" -a ! "${ANSSI_KARCH}" = "${ANSSI_ARCH}" ]; then
                AnssiEnd NA "Specifique a l'architecture ${ANSSI_KARCH} (systeme : ${ANSSI_ARCH})"
            elif [ -z "${ANSSI_KCONFIG_FILE}" ]; then
                AnssiEnd MANUAL "Configuration de compilation du noyau introuvable (/proc/config.gz, /boot/config-$(uname -r))"
            elif [ "${ANSSI_KID}" = "R18" -a ! "$(AnssiKconfigGet MODULES)" = "y" ]; then
                AnssiEnd OK "Support des modules desactive (CONFIG_MODULES non defini)"
            else
                if [ "${ANSSI_ARCH}" = "x86_64" -o "${ANSSI_ARCH}" = "i386" ]; then ANSSI_KLIST="${ANSSI_KLIST} ${ANSSI_KX86}"; fi
                AnssiKconfig "${ANSSI_KLIST}"
                ANSSI_KSTATUS=$(AnssiStatusFromCounts)
                if [ "${ANSSI_KSTATUS}" = "MANUAL" ]; then
                    AnssiEnd MANUAL "Options absentes de la configuration du noyau (compilateur ou version non concernes ?)"
                else
                    AnssiEnd ${ANSSI_KSTATUS} "${ANSSI_OKC} conforme(s); non conforme(s) : ${ANSSI_BADLIST:-aucune}"
                fi
            fi
        fi
    done 3<<EOF
R15;all;Options de compilation : gestion de la memoire;STRICT_KERNEL_RWX=y ARCH_OPTIONAL_KERNEL_RWX=y ARCH_HAS_STRICT_KERNEL_RWX=y DEBUG_WX=y DEBUG_FS=n STACKPROTECTOR|CC_STACKPROTECTOR=y STACKPROTECTOR_STRONG|CC_STACKPROTECTOR_STRONG=y DEVMEM=n SCHED_STACK_END_CHECK=y HARDENED_USERCOPY=y HARDENED_USERCOPY_FALLBACK=n VMAP_STACK=y REFCOUNT_FULL=y FORTIFY_SOURCE=y ACPI_CUSTOM_METHOD=n DEVKMEM=n PROC_KCORE=n COMPAT_VDSO=n SECURITY_DMESG_RESTRICT=y;RETPOLINE|MITIGATION_RETPOLINE=y LEGACY_VSYSCALL_NONE=y LEGACY_VSYSCALL_EMULATE=n LEGACY_VSYSCALL_XONLY=n X86_VSYSCALL_EMULATION=n
R16;all;Options de compilation : structures de donnees;DEBUG_CREDENTIALS=y DEBUG_NOTIFIERS=y DEBUG_LIST=y DEBUG_SG=y BUG_ON_DATA_CORRUPTION=y;
R17;all;Options de compilation : allocateur memoire;SLAB_FREELIST_RANDOM=y SLUB=y SLAB_FREELIST_HARDENED=y SLAB_MERGE_DEFAULT=n SLUB_DEBUG=y PAGE_POISONING=y PAGE_POISONING_NO_SANITY=y PAGE_POISONING_ZERO=y COMPAT_BRK=n;
R18;all;Options de compilation : modules noyau;STRICT_MODULE_RWX=y MODULE_SIG=y MODULE_SIG_FORCE=y MODULE_SIG_ALL=y MODULE_SIG_SHA512=y MODULE_SIG_HASH=sha512;
R19;all;Options de compilation : evenements anormaux;BUG=y PANIC_ON_OOPS=y PANIC_TIMEOUT=-1;
R20;all;Options de compilation : primitives de securite;SECCOMP=y SECCOMP_FILTER=y SECURITY=y SECURITY_YAMA=y SECURITY_SELINUX_DISABLE=n SECURITY_WRITABLE_HOOKS=n;
R21;all;Options de compilation : plugins du compilateur;GCC_PLUGINS=y GCC_PLUGIN_LATENT_ENTROPY=y GCC_PLUGIN_STACKLEAK=y GCC_PLUGIN_STRUCTLEAK=y GCC_PLUGIN_STRUCTLEAK_BYREF_ALL=y GCC_PLUGIN_RANDSTRUCT|GCC_PLUGIN_RANDSTRUCT_PERFORMANCE|RANDSTRUCT_FULL|RANDSTRUCT_PERFORMANCE=y;
R22;all;Options de compilation : pile reseau;IPV6=n SYN_COOKIES=y;
R23;all;Options de compilation : comportements divers;KEXEC=n HIBERNATION=n BINFMT_MISC=n LEGACY_PTYS=n MODULES=n;
R24;i386;Options de compilation : x86 32 bits;HIGHMEM64G=y X86_PAE=y DEFAULT_MMAP_MIN_ADDR=65536 RANDOMIZE_BASE=y;
R25;x86_64;Options de compilation : x86_64;X86_64=y DEFAULT_MMAP_MIN_ADDR=65536 RANDOMIZE_BASE=y RANDOMIZE_MEMORY=y PAGE_TABLE_ISOLATION|MITIGATION_PAGE_TABLE_ISOLATION=y IA32_EMULATION=n MODIFY_LDT_SYSCALL=n;
R26;arm;Options de compilation : ARM;DEFAULT_MMAP_MIN_ADDR=32768 VMSPLIT_3G=y STRICT_MEMORY_RWX|STRICT_KERNEL_RWX=y CPU_SW_DOMAIN_PAN=y OABI_COMPAT=n;
R27;arm64;Options de compilation : ARM 64 bits;DEFAULT_MMAP_MIN_ADDR=32768 RANDOMIZE_BASE=y ARM64_SW_TTBR0_PAN=y UNMAP_KERNEL_AT_EL0=y;
EOF
#
#########################################################################
#
# Chapter 6 - System configuration
#
#########################################################################
#
    AnssiChapter "6. Configuration systeme"

    if AnssiBegin R28 I L NO "Partitionnement type"; then
        AnssiResetCounts
        for ANSSI_ITEM in /boot:nosuid,nodev,noexec /opt:nosuid,nodev /tmp:nosuid,nodev,noexec /srv:nosuid,nodev \
                          /home:nosuid,nodev,noexec /proc:hidepid=2 /usr:nodev /var:nosuid,nodev,noexec \
                          /var/log:nosuid,nodev,noexec /var/tmp:nosuid,nodev,noexec; do
            ANSSI_MP="${ANSSI_ITEM%%:*}"; ANSSI_REQ=$(echo "${ANSSI_ITEM#*:}" | tr ',' ' ')
            # No boot partition in a container (the host boots)
            if [ "${ANSSI_MP}" = "/boot" -a -n "${ANSSI_CONTAINER}" ]; then continue; fi
            ANSSI_OPTS=$(awk -v m="${ANSSI_MP}" '$2==m { o=$4 } END { print o }' /proc/mounts 2> /dev/null)
            if [ -z "${ANSSI_OPTS}" ]; then
                # /boot may not be mounted (noauto, see R29): read fstab instead
                ANSSI_OPTS=$(awk -v m="${ANSSI_MP}" '$1 !~ /^#/ && $2==m { o=$4 } END { print o }' ${ROOTDIR}etc/fstab 2> /dev/null)
            fi
            if [ -z "${ANSSI_OPTS}" ]; then
                case "${ANSSI_MP}" in
                    /opt|/srv)
                        # Directory missing or empty: nothing to separate
                        if [ -z "$(ls -A ${ANSSI_MP} 2> /dev/null)" ]; then continue; fi
                    ;;
                esac
                AnssiBad "${ANSSI_MP} non separe"
                continue
            fi
            ANSSI_MISS=""
            for ANSSI_O in ${ANSSI_REQ}; do
                case ",${ANSSI_OPTS}," in
                    *",${ANSSI_O},"*) ;;
                    *)
                        if [ "${ANSSI_O}" = "hidepid=2" ] && echo ",${ANSSI_OPTS}," | grep -q ",hidepid=invisible,"; then continue; fi
                        ANSSI_MISS="${ANSSI_MISS}${ANSSI_MISS:+,}${ANSSI_O}"
                    ;;
                esac
            done
            if [ -z "${ANSSI_MISS}" ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "${ANSSI_MP} sans ${ANSSI_MISS}"; fi
        done
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_OKC} point(s) de montage conforme(s); ecarts : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R29 R L NO "Restreindre les acces au dossier /boot"; then
        if AnssiModeOk ${ROOTDIR}boot 077 && [ "$(stat -c '%U' ${ROOTDIR}boot 2> /dev/null)" = "root" ]; then
            if awk '$2=="/boot" { f=1 } END { exit !f }' /proc/mounts 2> /dev/null && \
               ! awk '$1 !~ /^#/ && $2=="/boot" && $4 ~ /noauto/ { f=1 } END { exit !f }' ${ROOTDIR}etc/fstab 2> /dev/null; then
                AnssiEnd PARTIAL "/boot reserve a root mais monte automatiquement (option noauto conseillee)"
            else
                AnssiEnd OK "/boot accessible uniquement par root"
            fi
        else
            AnssiEnd FAIL "/boot accessible a d'autres utilisateurs que root (mode $(stat -c '%a %U:%G' ${ROOTDIR}boot 2> /dev/null))"
        fi
    fi

    if AnssiBegin R30 M L YES "Desactiver les comptes utilisateur inutilises"; then
        # An account can log in if its shell is interactive, it has not expired, and it has either a
        # usable password or SSH keys (a locked password "!" does not block key authentication)
        ANSSI_TODAY=$(( $(date +%s) / 86400 ))
        # sshd keeps the first AuthorizedKeysFile it reads: drop-ins (included first) before sshd_config
        ANSSI_AKF=$(AnssiConf ${ROOTDIR}etc/ssh/sshd_config.d/*.conf ${ROOTDIR}etc/ssh/sshd_config | awk 'tolower($1)=="authorizedkeysfile" { $1 = ""; print; exit }')
        ANSSI_AKF=${ANSSI_AKF:-.ssh/authorized_keys .ssh/authorized_keys2}
        ANSSI_ACTIVE=""
        while IFS=: read -r ANSSI_U ANSSI_UHOME ANSSI_USHELL; do
            if [ -z "${ANSSI_U}" ]; then continue; fi
            case " ${ANSSI_NOLOGIN_SHELLS} " in *" ${ANSSI_USHELL} "*) continue ;; esac
            ANSSI_SH=$(awk -F: -v u="${ANSSI_U}" '$1==u { print $2 ":" $8 }' ${ROOTDIR}etc/shadow 2> /dev/null)
            ANSSI_PW="${ANSSI_SH%%:*}"; ANSSI_EXPIRE="${ANSSI_SH#*:}"
            if [ -n "${ANSSI_EXPIRE}" ] && [ "${ANSSI_EXPIRE}" -le "${ANSSI_TODAY}" ] 2> /dev/null; then continue; fi
            case "${ANSSI_PW}" in
                '!'*|'*'*)
                    ANSSI_KEYS=0
                    for ANSSI_K in ${ANSSI_AKF}; do
                        ANSSI_K=$(echo "${ANSSI_K}" | sed -e "s#%h#${ANSSI_UHOME}#g" -e "s#%u#${ANSSI_U}#g" -e 's#%%#%#g')
                        case "${ANSSI_K}" in /*) ;; *) ANSSI_K="${ANSSI_UHOME}/${ANSSI_K}" ;; esac
                        if [ -s "${ROOTDIR%/}${ANSSI_K}" ]; then ANSSI_KEYS=1; fi
                    done
                    if [ ${ANSSI_KEYS} -eq 1 ]; then ANSSI_ACTIVE="${ANSSI_ACTIVE} ${ANSSI_U}(cle SSH)"; fi
                ;;
                *) ANSSI_ACTIVE="${ANSSI_ACTIVE} ${ANSSI_U}" ;;
            esac
        done <<ANSSI_EOF
$(awk -F: -v min=${ANSSI_UID_MIN} -v max=${ANSSI_UID_MAX} '$3>=min && $3<=max { print $1 ":" $6 ":" $7 }' ${ROOTDIR}etc/passwd 2> /dev/null)
ANSSI_EOF
        # Remote user databases declared in NSS: their accounts are not in /etc/passwd
        ANSSI_NSS_REMOTE=$(echo " ${ANSSI_NSS_PASSWD} " | tr ' ' '\n' | grep -Ex 'ldap|sss|winbind|nis|nisplus|compat|db' | sort -u | tr '\n' ' ')
        if [ -n "${ANSSI_ACTIVE}" ]; then
            AnssiEnd MANUAL "Comptes utilisateur actifs a justifier :${ANSSI_ACTIVE}"
        elif [ -n "${ANSSI_NSS_REMOTE}" ]; then
            AnssiEnd MANUAL "Aucun compte local actif ; comptes de l'annuaire a revoir (NSS : ${ANSSI_NSS_REMOTE% })"
        else
            AnssiEnd OK "Aucun compte utilisateur local actif"
        fi
    fi

    if AnssiBegin R31 M L NO "Utiliser des mots de passe robustes"; then
        ANSSI_PWQ=$(echo "${ANSSI_PAM}" | grep -E '^-?password.*pam_(pwquality|cracklib|passwdqc)\.so')
        if [ -z "${ANSSI_PWQ}" ]; then
            AnssiEnd FAIL "Aucun controle de robustesse des mots de passe dans PAM (pam_pwquality, pam_passwdqc)"
        elif echo "${ANSSI_PWQ}" | grep -q "pam_passwdqc"; then
            AnssiEnd OK "pam_passwdqc configure"
        else
            ANSSI_MINLEN=$(echo "${ANSSI_PWQ}" | grep -o 'minlen=[0-9]*' | tail -n 1 | cut -d= -f2)
            if [ -z "${ANSSI_MINLEN}" ]; then
                ANSSI_MINLEN=$(AnssiConf ${ROOTDIR}etc/security/pwquality.conf ${ROOTDIR}etc/security/pwquality.conf.d/*.conf | awk -F= '$1 ~ /^minlen[[:space:]]*$/ { gsub(/[[:space:]]/, "", $2); v=$2 } END { print v }')
            fi
            ANSSI_MINLEN=${ANSSI_MINLEN:-8}
            if [ ${ANSSI_MINLEN} -ge 12 ]; then
                AnssiEnd OK "Controle de robustesse actif (minlen=${ANSSI_MINLEN})"
            else
                AnssiEnd PARTIAL "Controle de robustesse actif mais minlen=${ANSSI_MINLEN} (< 12 recommande)"
            fi
        fi
    fi

    if AnssiBegin R32 I L NO "Expirer les sessions utilisateur locales"; then
        ANSSI_TMOUT=$(AnssiConf ${ROOTDIR}etc/profile ${ROOTDIR}etc/profile.d/*.sh ${ROOTDIR}etc/bash.bashrc ${ROOTDIR}etc/bashrc ${ROOTDIR}etc/zsh/zprofile ${ROOTDIR}etc/zprofile | grep -E '(^|[[:space:]])TMOUT=[0-9]*[1-9]' | head -n 1)
        ANSSI_IDLE=$(AnssiConf ${ROOTDIR}etc/systemd/logind.conf ${ROOTDIR}etc/systemd/logind.conf.d/*.conf | grep -Ei '^StopIdleSessionSec=' | tail -n 1 | cut -d= -f2)
        if [ -n "${ANSSI_TMOUT}" ]; then
            AnssiEnd OK "${ANSSI_TMOUT}"
        elif [ -n "${ANSSI_IDLE}" -a ! "${ANSSI_IDLE}" = "infinity" -a ! "${ANSSI_IDLE}" = "0" ]; then
            AnssiEnd OK "systemd-logind StopIdleSessionSec=${ANSSI_IDLE}"
        else
            AnssiEnd FAIL "Ni TMOUT (shells) ni StopIdleSessionSec (systemd-logind) configure"
        fi
    fi

    if AnssiBegin R33 I L YES "Imputabilite des actions d'administration"; then
        ANSSI_ROOTPW=$(awk -F: '$1=="root" { print $2 }' ${ROOTDIR}etc/shadow 2> /dev/null)
        ANSSI_ROOTLOCKED=0
        case "${ANSSI_ROOTPW}" in '!'*|'*'*) ANSSI_ROOTLOCKED=1 ;; esac
        # Login shell disabled: another way to neutralise root (see guide R33)
        case " ${ANSSI_NOLOGIN_SHELLS} " in *" $(awk -F: '$1=="root" { print $7 }' ${ROOTDIR}etc/passwd 2> /dev/null) "*) ANSSI_ROOTLOCKED=1 ;; esac
        ANSSI_EXECVE=0
        if [ -n "${AUDITCTLBINARY:-}" ] && ${AUDITCTLBINARY} -l 2> /dev/null | grep -q "execve"; then ANSSI_EXECVE=1
        elif AnssiConf ${ROOTDIR}etc/audit/audit.rules ${ROOTDIR}etc/audit/rules.d/*.rules | grep -q "execve"; then ANSSI_EXECVE=1
        fi
        if [ ${ANSSI_ROOTLOCKED} -eq 1 -a -n "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd OK "Compte root verrouille, administration via sudo"
        elif [ ${ANSSI_EXECVE} -eq 1 ]; then
            AnssiEnd OK "Creation des processus journalisee par auditd (execve)"
        else
            [ ${ANSSI_ROOTLOCKED} -eq 0 ] && AnssiDetail "compte root non verrouille"
            [ -z "${ANSSI_SUDO_BIN}" ] && AnssiDetail "sudo absent"
            AnssiEnd FAIL "pas de journalisation auditd des execve"
        fi
    fi

    if AnssiBegin R34 I L YES "Desactiver les comptes de service"; then
        AnssiResetCounts
        while IFS=: read -r ANSSI_U ANSSI_X ANSSI_UID ANSSI_GID ANSSI_GECOS ANSSI_HOME ANSSI_SHELL; do
            if [ "${ANSSI_UID}" = "0" ] || [ ${ANSSI_UID} -ge ${ANSSI_UID_MIN} -a ${ANSSI_UID} -le ${ANSSI_UID_MAX} ] 2> /dev/null; then continue; fi
            ANSSI_PROBLEM=""
            case " ${ANSSI_NOLOGIN_SHELLS} " in *" ${ANSSI_SHELL} "*) ;; *) ANSSI_PROBLEM="shell ${ANSSI_SHELL}" ;; esac
            if [ -r ${ROOTDIR}etc/shadow ]; then
                ANSSI_PW=$(awk -F: -v u="${ANSSI_U}" '$1==u { print $2 }' ${ROOTDIR}etc/shadow 2> /dev/null)
                case "${ANSSI_PW}" in
                    '!'*|'*'*) ;;
                    '') ANSSI_PROBLEM="${ANSSI_PROBLEM} sans mot de passe" ;;
                    *) ANSSI_PROBLEM="${ANSSI_PROBLEM} mot de passe actif" ;;
                esac
            fi
            if [ -n "${ANSSI_PROBLEM}" ]; then AnssiBad "${ANSSI_U} (${ANSSI_PROBLEM# })"; else ANSSI_OKC=$((ANSSI_OKC + 1)); fi
        done < ${ROOTDIR}etc/passwd
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_OKC} compte(s) de service desactive(s); actifs : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R35 I L NO "Comptes de service uniques et exclusifs"; then
        ANSSI_NOBODY=$(ps -eo user=,comm= 2> /dev/null | awk '$1=="nobody" || $1=="nogroup" || $1=="nfsnobody" { print $2 }' | sort -u | tr '\n' ' ')
        if [ -n "${ANSSI_NOBODY}" ]; then
            AnssiEnd FAIL "Processus executes sous le compte partage nobody : ${ANSSI_NOBODY}"
        else
            AnssiEnd MANUAL "Aucun service sous nobody ; verifier que chaque service metier a son propre compte"
        fi
    fi

    if AnssiBegin R36 R L NO "Modifier la valeur par defaut de UMASK"; then
        ANSSI_UMASKS=$(AnssiConf ${ROOTDIR}etc/profile ${ROOTDIR}etc/profile.d/*.sh ${ROOTDIR}etc/bash.bashrc ${ROOTDIR}etc/bashrc | grep -Eo '(^|[[:space:];])umask[[:space:]]+[0-7]{3,4}' | awk '{print $NF}')
        ANSSI_UMASKS="${ANSSI_UMASKS} $(AnssiConf ${ROOTDIR}etc/login.defs | awk '$1=="UMASK" { print $2 }')"
        # pam_umask: an explicit umask= argument takes precedence over UMASK in login.defs
        ANSSI_UMASKS="${ANSSI_UMASKS} $(AnssiConf ${ROOTDIR}etc/pam.d/* | grep -E 'pam_umask\.so' | grep -Eo 'umask=[0-7]{3,4}' | cut -d= -f2)"
        AnssiResetCounts
        for ANSSI_V in ${ANSSI_UMASKS}; do
            case "${ANSSI_V}" in 077|0077) ANSSI_OKC=$((ANSSI_OKC + 1)) ;; *) AnssiBad "umask ${ANSSI_V}" ;; esac
        done
        if [ ${ANSSI_OKC} -gt 0 -a ${ANSSI_BADC} -eq 0 ]; then
            AnssiEnd OK "UMASK 0077 pour les shells; UMASK des services (UMask=0027) a verifier"
        elif [ ${ANSSI_OKC} -eq 0 -a ${ANSSI_BADC} -eq 0 ]; then
            AnssiEnd FAIL "Aucun UMASK defini dans /etc/profile, /etc/login.defs ni pam_umask (defaut 0022)"
        else
            AnssiEnd FAIL "Valeur(s) moins restrictive(s) que 0077 : ${ANSSI_BADLIST}"
        fi
    fi

    if AnssiBegin R37 R L NO "Utiliser un controle d'acces obligatoire (MAC)"; then
        if [ ${ANSSI_SELINUX_ENFORCING} -eq 1 ]; then
            AnssiEnd OK "SELinux en mode enforcing"
        elif [ ${ANSSI_APPARMOR} -eq 1 ]; then
            AnssiEnd OK "AppArmor actif"
        elif [ ${ANSSI_SELINUX} -eq 1 ]; then
            AnssiEnd FAIL "SELinux charge mais en mode permissive"
        else
            AnssiEnd FAIL "Aucun LSM de type MAC actif (SELinux, AppArmor)"
        fi
    fi

    if AnssiBegin R38 R L NO "Groupe dedie a l'usage de sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_SUDO_REAL=$(readlink -f "${ANSSI_SUDO_BIN}" 2> /dev/null); ANSSI_SUDO_REAL=${ANSSI_SUDO_REAL:-${ANSSI_SUDO_BIN}}
            ANSSI_SUDO_GRP=$(stat -c '%G' "${ANSSI_SUDO_REAL}" 2> /dev/null)
            if AnssiModeOk "${ANSSI_SUDO_REAL}" 01 && [ ! "${ANSSI_SUDO_GRP}" = "root" ]; then
                AnssiEnd OK "${ANSSI_SUDO_REAL} executable uniquement par le groupe ${ANSSI_SUDO_GRP}"
            else
                AnssiEnd FAIL "${ANSSI_SUDO_REAL} executable par tous ($(stat -c '%a %U:%G' "${ANSSI_SUDO_REAL}" 2> /dev/null)) : restreindre a un groupe dedie (ex. 4750 root:sudogrp)"
            fi
        fi
    fi

    if AnssiBegin R39 I L YES "Directives de configuration sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_DEFAULTS=$(echo "${ANSSI_SUDOERS}" | grep -E '^Defaults[[:space:]]' | sed 's/^Defaults[[:space:]]*//' | tr ',' '\n' | \
                awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0=="") next; v="on"; n=$0
                       if (substr(n,1,1)=="!") { n=substr(n,2); v="off" }
                       else if (index(n,"=")>0) { v=substr(n,index(n,"=")+1); n=substr(n,1,index(n,"=")-1); gsub(/[ "+]/, "", v); gsub(/ /, "", n) }
                       d[n]=v } END { for (k in d) print k "=" d[k] }')
            AnssiResetCounts
            for ANSSI_D in noexec requiretty use_pty ignore_dot env_reset umask; do
                ANSSI_V=$(echo "${ANSSI_DEFAULTS}" | awk -F= -v k="${ANSSI_D}" '$1==k { print $2 }')
                case "${ANSSI_D}" in
                    env_reset) [ -z "${ANSSI_V}" ] && ANSSI_V="on" ;;  # enabled by default in sudo
                esac
                case "${ANSSI_D}:${ANSSI_V}" in
                    umask:0077|umask:077|umask:0027|umask:027) ANSSI_OKC=$((ANSSI_OKC + 1)) ;;
                    umask:*) AnssiBad "umask${ANSSI_V:+=${ANSSI_V}}" ;;
                    *:on) ANSSI_OKC=$((ANSSI_OKC + 1)) ;;
                    *) AnssiBad "${ANSSI_D}" ;;
                esac
            done
            AnssiEnd $(AnssiStatusFromCounts) "Directives Defaults manquantes : ${ANSSI_BADLIST:-aucune}"
        fi
    fi

    if AnssiBegin R40 I L YES "Utilisateurs cibles non privilegies pour sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_N=$(echo "${ANSSI_SUDO_RULES}" | awk -F= 'NF>1 { r=$2; if (r !~ /^[[:space:]]*\(/ || r ~ /\([^)]*(ALL|root)/) c++ } END { print c+0 }')
            if [ ${ANSSI_N} -eq 0 ]; then
                AnssiEnd OK "Aucune regle sudo a destination de root"
            else
                AnssiEnd MANUAL "${ANSSI_N} regle(s) sudo a destination de root/ALL : limiter aux cas strictement necessaires"
            fi
        fi
    fi

    if AnssiBegin R41 R L YES "Limiter les commandes sudo avec la directive EXEC"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        elif ! echo "${ANSSI_SUDOERS}" | grep -E '^Defaults[[:space:]]' | grep -Eq '(^|[[:space:],])noexec([[:space:],]|$)'; then
            AnssiEnd FAIL "NOEXEC n'est pas applique par defaut : toutes les commandes sudo peuvent lancer des sous-processus"
        else
            ANSSI_N=$(echo "${ANSSI_SUDO_RULES}" | grep -c "EXEC:")
            if [ ${ANSSI_N} -eq 0 ]; then AnssiEnd OK "Aucune regle avec EXEC"; else AnssiEnd MANUAL "${ANSSI_N} regle(s) avec EXEC a justifier"; fi
        fi
    fi

    if AnssiBegin R42 I L YES "Bannir les negations dans les regles sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_N=$(echo "${ANSSI_SUDO_RULES}" | awk '{ i=index($0,"="); if (i>0 && substr($0,i+1) ~ /!/) c++ } END { print c+0 }')
            if [ ${ANSSI_N} -eq 0 ]; then AnssiEnd OK "Aucune negation"; else AnssiEnd FAIL "${ANSSI_N} regle(s) sudo utilisant une negation (contournable)"; fi
        fi
    fi

    if AnssiBegin R43 I L YES "Preciser les arguments dans les regles sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_WILD=$(echo "${ANSSI_SUDO_RULES}" | awk '{ i=index($0,"="); if (i>0 && substr($0,i+1) ~ /\*/) c++ } END { print c+0 }')
            ANSSI_ALLC=$(echo "${ANSSI_SUDO_RULES}" | awk '{ i=index($0,"="); s=substr($0,i+1); sub(/^[[:space:]]*\([^)]*\)/, "", s); gsub(/[A-Z_]+:/, "", s); if (s ~ /(^|,)[[:space:]]*ALL[[:space:]]*(,|$)/) c++ } END { print c+0 }')
            if [ ${ANSSI_WILD} -eq 0 -a ${ANSSI_ALLC} -eq 0 ]; then
                AnssiEnd OK "Pas de joker ni de commande ALL"
            else
                AnssiEnd FAIL "${ANSSI_ALLC} regle(s) autorisant toute commande (ALL), ${ANSSI_WILD} regle(s) avec joker '*'"
            fi
        fi
    fi

    if AnssiBegin R44 I L YES "Editer les fichiers de maniere securisee avec sudo"; then
        if [ -z "${ANSSI_SUDO_BIN}" ]; then
            AnssiEnd NA "sudo non installe"
        else
            ANSSI_ED=$(echo "${ANSSI_SUDO_RULES}" | grep -Eo '/[^ ,]*/(vi|vim|nvim|view|nano|emacs|ed|joe|mcedit|pico|jed)([[:space:],]|$)' | sort -u | tr '\n' ' ')
            if [ -z "${ANSSI_ED}" ]; then AnssiEnd OK "Aucun editeur appele directement"; else AnssiEnd FAIL "Editeurs autorises directement via sudo (utiliser sudoedit) : ${ANSSI_ED}"; fi
        fi
    fi

    if AnssiBegin R45 R L YES "Activer les profils de securite AppArmor"; then
        if [ ${ANSSI_SELINUX} -eq 1 ]; then
            AnssiEnd NA "SELinux utilise"
        elif [ ${ANSSI_APPARMOR_AVAILABLE} -eq 0 ]; then
            AnssiEnd NA "AppArmor non supporte par ce noyau"
        elif [ ${ANSSI_APPARMOR} -eq 0 ]; then
            AnssiEnd FAIL "AppArmor disponible mais desactive"
        else
            ANSSI_PROFILES=/sys/kernel/security/apparmor/profiles
            ANSSI_TOTAL=$(wc -l < ${ANSSI_PROFILES} 2> /dev/null | tr -d ' ')
            ANSSI_COMPLAIN=$(grep -c "(complain)" ${ANSSI_PROFILES} 2> /dev/null)
            ANSSI_UNCONF=""
            if command -v aa-status > /dev/null 2>&1; then
                ANSSI_UNCONF=$(aa-status 2> /dev/null | awk '/processes are unconfined but have a profile defined/ { print $1 }')
            fi
            # Complain-mode profiles whose program is installed (the only ones with an effect today);
            # the attachment path is read from the profile declarations in /etc/apparmor.d
            ANSSI_CPL_INST=""; ANSSI_CPL_UNK=0
            if [ "${ANSSI_COMPLAIN:-0}" -gt 0 ]; then
                ANSSI_AAMAP=$(for ANSSI_F in ${ROOTDIR}etc/apparmor.d/*; do if [ -f "${ANSSI_F}" ]; then AnssiConf "${ANSSI_F}"; fi; done | awk '
                    # Expands {a,b} alternatives (nested allowed) into one path per line
                    function ex(s,   i, j, d, c, pre, body, post, n, parts, k, res, cur) {
                        i = index(s, "{"); if (!i) return s
                        d = 0; for (j = i; j <= length(s); j++) { c = substr(s, j, 1); if (c == "{") d++; else if (c == "}") { d--; if (!d) break } }
                        pre = substr(s, 1, i - 1); body = substr(s, i + 1, j - i - 1); post = substr(s, j + 1)
                        n = 0; d = 0; cur = ""
                        for (k = 1; k <= length(body); k++) { c = substr(body, k, 1); if (c == "{") d++; if (c == "}") d--; if (c == "," && !d) { parts[++n] = cur; cur = "" } else cur = cur c }
                        parts[++n] = cur
                        res = ""; for (k = 1; k <= n; k++) res = res (res == "" ? "" : "\n") ex(pre parts[k] post)
                        return res
                    }
                    { sub(/[[:space:]]+$/, "") }
                    /\{$/ {
                        name = ""; att = ""
                        if ($1 == "profile") { name = $2; if ($3 ~ /^(\/|@\{)/) att = $3 }
                        else if ($1 ~ /^(\/|@\{)/) { name = $1; att = $1 }
                        if (name == "" || att == "" || name ~ /^"/) next
                        gsub(/@\{bin\}/, "/{,usr/}bin", att); gsub(/@\{sbin\}/, "/{,usr/}sbin", att)
                        gsub(/@\{lib\}/, "/{,usr/}lib{,32,64}", att); gsub(/@\{libexec\}/, "/{,usr/}lib{,exec}", att)
                        if (att ~ /@\{/) next
                        n = split(ex(att), r, "\n"); for (k = 1; k <= n; k++) print name "\t" r[k]
                    }')
                while IFS= read -r ANSSI_P; do
                    case "${ANSSI_P}" in ""|*//*) continue ;; esac
                    ANSSI_C=$(echo "${ANSSI_AAMAP}" | awk -F'\t' -v n="${ANSSI_P}" '$1 == n { print $2 }')
                    if [ -z "${ANSSI_C}" ]; then ANSSI_CPL_UNK=$((ANSSI_CPL_UNK + 1)); continue; fi
                    ANSSI_FOUND=0
                    for ANSSI_G in ${ANSSI_C}; do
                        for ANSSI_Q in ${ROOTDIR%/}${ANSSI_G}; do if [ -e "${ANSSI_Q}" ]; then ANSSI_FOUND=1; fi; done
                    done
                    if [ ${ANSSI_FOUND} -eq 1 ]; then ANSSI_CPL_INST="${ANSSI_CPL_INST} ${ANSSI_P}"; fi
                done <<ANSSI_EOF
$(sed -n 's/ (complain)$//p' ${ANSSI_PROFILES} 2> /dev/null)
ANSSI_EOF
            fi
            ANSSI_CPL_MSG=" (aucun pour un programme installe)"
            if [ -n "${ANSSI_CPL_INST}" ]; then ANSSI_CPL_MSG=" (pour des programmes installes :${ANSSI_CPL_INST})"; fi
            if [ ${ANSSI_CPL_UNK} -gt 0 ]; then ANSSI_CPL_MSG="${ANSSI_CPL_MSG}, ${ANSSI_CPL_UNK} sans chemin determine"; fi
            if [ "${ANSSI_TOTAL:-0}" -eq 0 ]; then
                AnssiEnd FAIL "AppArmor actif mais aucun profil charge"
            elif [ "${ANSSI_COMPLAIN:-0}" -gt 0 ]; then
                AnssiEnd FAIL "${ANSSI_COMPLAIN} profil(s) en mode complain${ANSSI_CPL_MSG}, ${ANSSI_UNCONF:-0} processus non confine(s) malgre un profil"
            elif [ "${ANSSI_UNCONF:-0}" -gt 0 ]; then
                AnssiEnd FAIL "0 profil en mode complain, ${ANSSI_UNCONF} processus non confine(s) malgre un profil"
            else
                AnssiEnd OK "${ANSSI_TOTAL} profil(s) charge(s) en mode enforce"
            fi
        fi
    fi

    if AnssiBegin R46 E L NO "Activer SELinux avec la politique targeted"; then
        if [ ${ANSSI_APPARMOR} -eq 1 ]; then
            AnssiEnd NA "AppArmor utilise"
        elif [ ${ANSSI_SELINUX} -eq 0 -a ! -f ${ROOTDIR}etc/selinux/config ]; then
            AnssiEnd NA "SELinux non supporte par la distribution"
        else
            ANSSI_SEMODE=$(AnssiConf ${ROOTDIR}etc/selinux/config | awk -F= '$1=="SELINUX" { print $2 }')
            ANSSI_SETYPE=$(AnssiConf ${ROOTDIR}etc/selinux/config | awk -F= '$1=="SELINUXTYPE" { print $2 }')
            if [ ${ANSSI_SELINUX_ENFORCING} -eq 1 -a "${ANSSI_SEMODE}" = "enforcing" ] && [ "${ANSSI_SETYPE}" = "targeted" -o "${ANSSI_SETYPE}" = "default" ]; then
                AnssiEnd OK "SELinux enforcing, politique ${ANSSI_SETYPE}"
            else
                AnssiEnd FAIL "SELinux : mode courant enforcing=${ANSSI_SELINUX_ENFORCING}, configuration SELINUX=${ANSSI_SEMODE:-?} SELINUXTYPE=${ANSSI_SETYPE:-?}"
            fi
        fi
    fi

    if AnssiBegin R47 E L YES "Confiner les utilisateurs interactifs non privilegies"; then
        if [ ${ANSSI_SELINUX} -eq 0 ]; then
            AnssiEnd NA "SELinux non actif"
        elif command -v semanage > /dev/null 2>&1; then
            ANSSI_DEF=$(semanage login -l 2> /dev/null | awk '$1=="__default__" { print $2 }')
            case "${ANSSI_DEF}" in
                unconfined_u|"") AnssiEnd FAIL "Les utilisateurs sont associes par defaut a ${ANSSI_DEF:-unconfined_u}" ;;
                *) AnssiEnd OK "Utilisateur SELinux par defaut : ${ANSSI_DEF}" ;;
            esac
        else
            AnssiEnd MANUAL "semanage absent : verifier 'semanage login -l'"
        fi
    fi

    if AnssiBegin R48 E L NO "Parametrer les variables SELinux"; then
        if [ ${ANSSI_SELINUX} -eq 0 ]; then
            AnssiEnd NA "SELinux non actif"
        else
            AnssiResetCounts
            # Each item: alternatives name=expected value (Debian names, then Red Hat)
            for ANSSI_ITEM in allow_execheap=0,selinuxuser_execheap=0 allow_execmem=0,deny_execmem=1 allow_execstack=0,selinuxuser_execstack=0 secure_mode_insmod=1 ssh_sysadm_login=0; do
                ANSSI_MATCH=0; ANSSI_SEEN=""
                for ANSSI_B in $(echo "${ANSSI_ITEM}" | tr ',' ' '); do
                    ANSSI_F="/sys/fs/selinux/booleans/${ANSSI_B%%=*}"
                    if [ -r "${ANSSI_F}" ]; then
                        ANSSI_V=$(awk '{ print $1 }' ${ANSSI_F} 2> /dev/null)
                        if [ "${ANSSI_V}" = "${ANSSI_B#*=}" ]; then ANSSI_MATCH=1
                        elif [ -z "${ANSSI_SEEN}" ]; then ANSSI_SEEN="${ANSSI_B%%=*}=${ANSSI_V} (attendu ${ANSSI_B#*=})"; fi
                    fi
                done
                # Reported under the boolean's real name on this system, with its current value
                if [ ${ANSSI_MATCH} -eq 1 ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); elif [ -n "${ANSSI_SEEN}" ]; then AnssiBad "${ANSSI_SEEN}"; fi
            done
            AnssiEnd $(AnssiStatusFromCounts) "Booleens non conformes : ${ANSSI_BADLIST:-aucun}"
        fi
    fi

    if AnssiBegin R49 E L NO "Desinstaller les outils de debogage SELinux"; then
        if [ -x /usr/sbin/setroubleshootd -o -x /usr/bin/sealert ] || AnssiServiceActive setroubleshootd setroubleshootd; then
            AnssiEnd FAIL "setroubleshoot installe (setroubleshoot, setroubleshoot-server, setroubleshoot-plugins)"
        elif [ ${ANSSI_SELINUX} -eq 0 ]; then
            AnssiEnd NA "SELinux non actif"
        else
            AnssiEnd OK "setroubleshoot absent"
        fi
    fi

    if AnssiBegin R50 I L YES "Droits d'acces aux fichiers sensibles"; then
        AnssiResetCounts
        for ANSSI_F in ${ROOTDIR}etc/shadow ${ROOTDIR}etc/gshadow ${ROOTDIR}etc/shadow- ${ROOTDIR}etc/gshadow-; do
            AnssiPerm "${ANSSI_F}" 0137 "root" "root shadow"
        done
        for ANSSI_F in ${ROOTDIR}etc/passwd ${ROOTDIR}etc/group; do
            AnssiPerm "${ANSSI_F}" 0133 "root" "root"
        done
        for ANSSI_F in ${ROOTDIR}etc/sudoers ${ROOTDIR}etc/sudoers.d ${ROOTDIR}etc/sudoers.d/* ${ROOTDIR}etc/security/opasswd; do
            AnssiPerm "${ANSSI_F}" 0027 "root" "*"
        done
        for ANSSI_F in ${ROOTDIR}etc/ssh/ssh_host_*_key; do
            AnssiPerm "${ANSSI_F}" 0037 "root" "*"
        done
        AnssiPerm ${ROOTDIR}root 0007 "root" "*"
        for ANSSI_F in ${ROOTDIR}boot/grub/grub.cfg ${ROOTDIR}boot/grub2/grub.cfg ${ROOTDIR}boot/grub2/user.cfg; do
            if [ -f "${ANSSI_F}" ] && grep -q "password" "${ANSSI_F}" 2> /dev/null; then AnssiPerm "${ANSSI_F}" 0077 "root" "*"; fi
        done
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_OKC} fichier(s) conforme(s); trop permissifs : ${ANSSI_BADLIST:-aucun}"
    fi

    if AnssiBegin R51 R L NO "Changer les secrets et droits d'acces des l'installation"; then
        AnssiEnd MANUAL "Verifier le remplacement des secrets par defaut (comptes, cles, certificats) apres installation"
    fi

    if AnssiBegin R52 I L NO "Restreindre les acces aux sockets et pipes nommes"; then
        ANSSI_IPC=$(${FINDBINARY} /tmp /var/tmp /dev/shm -maxdepth 1 \( -type s -o -type p \) 2> /dev/null | head -n 10 | tr '\n' ' ')
        if [ -n "${ANSSI_IPC}" ]; then
            AnssiEnd FAIL "Sockets/pipes a la racine d'un repertoire temporaire partage : ${ANSSI_IPC}"
        else
            AnssiEnd OK "Aucune socket ni pipe a la racine de /tmp, /var/tmp, /dev/shm"
        fi
    fi

    if AnssiBegin R53 M M YES "Fichiers sans utilisateur ou groupe connu"; then
        AnssiFsScan
        if [ ${ANSSI_NOOWNER_N} -eq 0 ]; then AnssiEnd OK "Aucun fichier orphelin"; else AnssiEnd FAIL "${ANSSI_NOOWNER_N} fichier(s) sans proprietaire connu :${ANSSI_NOOWNER}"; fi
    fi

    if AnssiBegin R54 M M YES "Sticky bit sur les repertoires inscriptibles"; then
        AnssiFsScan
        if [ ${ANSSI_WWNOSTICKY_N} -eq 0 -a ${ANSSI_WWNONROOT_N} -eq 0 ]; then
            AnssiEnd OK "Tous les repertoires inscriptibles par tous ont le sticky bit et appartiennent a root"
        else
            [ ${ANSSI_WWNOSTICKY_N} -gt 0 ] && AnssiDetail "${ANSSI_WWNOSTICKY_N} sans sticky bit :${ANSSI_WWNOSTICKY}"
            [ ${ANSSI_WWNONROOT_N} -gt 0 ] && AnssiDetail "${ANSSI_WWNONROOT_N} non detenu(s) par root :${ANSSI_WWNONROOT}"
            AnssiEnd FAIL
        fi
    fi

    if AnssiBegin R55 I L NO "Separer les repertoires temporaires des utilisateurs"; then
        ANSSI_PAMS="${ROOTDIR}etc/pam.d/common-session ${ROOTDIR}etc/pam.d/system-login ${ROOTDIR}etc/pam.d/system-auth ${ROOTDIR}etc/pam.d/password-auth ${ROOTDIR}etc/pam.d/login ${ROOTDIR}etc/pam.d/sshd"
        # Directories actually polyinstantiated by pam_namespace (namespace.conf is empty by default on RHEL-like systems)
        ANSSI_POLY=$(AnssiConf ${ROOTDIR}etc/security/namespace.conf ${ROOTDIR}etc/security/namespace.d/*.conf | awk '{ print $1 }' | grep -E '^(/tmp|/var/tmp|\$HOME/tmp|\$USER)' | tr '\n' ' ')
        if AnssiConf ${ANSSI_PAMS} | grep -Eq '^-?session.*pam_mktemp\.so'; then
            AnssiEnd OK "pam_mktemp configure"
        elif AnssiConf ${ANSSI_PAMS} | grep -Eq '^-?session.*pam_namespace\.so'; then
            if [ -n "${ANSSI_POLY}" ]; then AnssiEnd OK "pam_namespace configure (repertoires polyinstancies : ${ANSSI_POLY% })"
            else AnssiEnd FAIL "pam_namespace charge mais aucun repertoire temporaire polyinstancie dans /etc/security/namespace.conf"; fi
        else
            AnssiEnd FAIL "Ni pam_namespace ni pam_mktemp : repertoire temporaire partage entre utilisateurs"
        fi
    fi

    if AnssiBegin R56 M M YES "Executables setuid/setgid de confiance"; then
        AnssiFsScan
        if ! AnssiHasPkgManager; then
            AnssiEnd MANUAL "${ANSSI_SUID_N} executable(s) setuid/setgid a verifier (gestionnaire de paquets non supporte)"
        else
            ANSSI_UNPKG=""; ANSSI_N=0
            for ANSSI_F in ${ANSSI_SUID}; do
                if ! AnssiPkgOwns "${ANSSI_F}"; then ANSSI_N=$((ANSSI_N + 1)); ANSSI_UNPKG="${ANSSI_UNPKG} ${ANSSI_F}"; fi
            done
            if [ ${ANSSI_N} -eq 0 ]; then
                AnssiEnd OK "${ANSSI_SUID_N} executable(s) setuid/setgid, tous issus de paquets"
            else
                AnssiEnd FAIL "${ANSSI_N} executable(s) setuid/setgid hors paquets :${ANSSI_UNPKG}"
            fi
        fi
    fi

    if AnssiBegin R57 R M YES "Limiter les executables setuid root/setgid root"; then
        AnssiFsScan
        if [ ${ANSSI_SUIDROOT_N} -eq 0 ]; then
            AnssiEnd OK "Aucun executable setuid/setgid root"
        else
            AnssiEnd MANUAL "${ANSSI_SUIDROOT_N} executable(s) setuid/setgid root a justifier :${ANSSI_SUIDROOT}"
        fi
    fi

    if AnssiBegin R58 M L NO "N'installer que les paquets strictement necessaires"; then
        case "${ANSSI_PKGMGR}" in
            dpkg)   ANSSI_NPKG=$(dpkg-query -f '${db:Status-Abbrev}\n' -W 2> /dev/null | grep -c '^ii') ;;
            rpm)    ANSSI_NPKG=$(rpm -qa 2> /dev/null | wc -l | tr -d ' ') ;;
            pacman) ANSSI_NPKG=$(pacman -Qq 2> /dev/null | wc -l | tr -d ' ') ;;
            apk)    ANSSI_NPKG=$(apk info 2> /dev/null | wc -l | tr -d ' ') ;;
            *)      ANSSI_NPKG="?" ;;
        esac
        if [ -x /usr/bin/Xorg -o -x /usr/lib/xorg/Xorg -o -x /usr/libexec/Xorg -o -x /usr/bin/Xwayland ]; then
            AnssiEnd FAIL "Serveur graphique (X/Xwayland) installe ; ${ANSSI_NPKG:-?} paquets installes"
        else
            AnssiEnd MANUAL "${ANSSI_NPKG:-?} paquets installes : justifier chaque paquet"
        fi
    fi

    if AnssiBegin R59 M L NO "Utiliser des depots de paquets de confiance"; then
        ANSSI_INSECURE=""
        if AnssiConf ${ROOTDIR}etc/apt/sources.list ${ROOTDIR}etc/apt/sources.list.d/* | grep -Eiq 'trusted=yes|allow-insecure=yes|^Trusted:[[:space:]]*yes'; then ANSSI_INSECURE="${ANSSI_INSECURE} apt:trusted=yes"; fi
        if AnssiConf ${ROOTDIR}etc/apt/apt.conf ${ROOTDIR}etc/apt/apt.conf.d/* | grep -Eiq 'AllowUnauthenticated[[:space:]]+"?(true|1|yes)'; then ANSSI_INSECURE="${ANSSI_INSECURE} apt:AllowUnauthenticated"; fi
        if AnssiConf ${ROOTDIR}etc/yum.repos.d/*.repo ${ROOTDIR}etc/dnf/dnf.conf ${ROOTDIR}etc/yum.conf ${ROOTDIR}etc/zypp/repos.d/*.repo | grep -Eq '^gpgcheck[[:space:]]*=[[:space:]]*(0|false|no)'; then ANSSI_INSECURE="${ANSSI_INSECURE} gpgcheck=0"; fi
        if AnssiConf ${ROOTDIR}etc/pacman.conf | grep -Eiq '^SigLevel.*(Never|TrustAll)'; then ANSSI_INSECURE="${ANSSI_INSECURE} pacman:SigLevel"; fi
        # dnf 4 / yum: local packages (dnf install ./file.rpm) are not verified unless localpkg_gpgcheck is enabled
        # (option removed in dnf5, which verifies them according to gpgcheck)
        for ANSSI_F in ${ROOTDIR}etc/dnf/dnf.conf ${ROOTDIR}etc/yum.conf; do
            if [ -f "${ANSSI_F}" -a ! -L "${ANSSI_F}" ] && ! command -v dnf5 > /dev/null 2>&1; then
                if ! AnssiConf "${ANSSI_F}" | grep -Eiq '^localpkg_gpgcheck[[:space:]]*=[[:space:]]*(1|true|yes|on)[[:space:]]*$'; then
                    ANSSI_INSECURE="${ANSSI_INSECURE} ${ANSSI_F##*/}:localpkg_gpgcheck"
                fi
                break
            fi
        done
        if [ -n "${ANSSI_INSECURE}" ]; then
            AnssiEnd FAIL "Verification des signatures desactivee :${ANSSI_INSECURE}"
        else
            AnssiEnd MANUAL "Signatures verifiees ; verifier que seuls des depots officiels ou internes sont configures"
        fi
    fi

    if AnssiBegin R60 R L NO "Utiliser des depots de paquets durcis"; then
        AnssiEnd MANUAL "Privilegier les depots et paquets durcis proposes par la distribution"
    fi

    if AnssiBegin R61 M L NO "Effectuer des mises a jour regulieres"; then
        ANSSI_AUTO=""
        if AnssiConf ${ROOTDIR}etc/apt/apt.conf.d/* | grep -Eq 'APT::Periodic::Unattended-Upgrade[[:space:]]+"[1-9]'; then ANSSI_AUTO="unattended-upgrades"; fi
        for ANSSI_U in dnf-automatic.timer dnf-automatic-install.timer dnf5-automatic.timer yum-cron.service packagekit-offline-update.service; do
            if AnssiUnitEnabled ${ANSSI_U}; then ANSSI_AUTO="${ANSSI_AUTO} ${ANSSI_U}"; fi
        done
        if [ -n "${ANSSI_AUTO}" ]; then
            AnssiEnd OK "Mises a jour automatiques : ${ANSSI_AUTO}"
        else
            AnssiEnd MANUAL "Aucun mecanisme de mise a jour automatique detecte : verifier la procedure de mise a jour de securite"
        fi
    fi
#
#########################################################################
#
# Chapter 7 - Services configuration
#
#########################################################################
#
    AnssiChapter "7. Configuration des services"

    if AnssiBegin R62 M L NO "Desactiver les services non necessaires"; then
        ANSSI_SVC=""
        for ANSSI_ITEM in avahi-daemon:avahi-daemon cups:cupsd cups-browsed:cups-browsed isc-dhcp-server:dhcpd dhcpd:dhcpd bluetooth:bluetoothd; do
            if AnssiServiceActive "${ANSSI_ITEM%%:*}" "${ANSSI_ITEM#*:}"; then ANSSI_SVC="${ANSSI_SVC} ${ANSSI_ITEM%%:*}"; fi
        done
        if AnssiServiceActive rpcbind rpcbind && ! AnssiServiceActive nfs-server nfsd; then ANSSI_SVC="${ANSSI_SVC} rpcbind(sans-NFS)"; fi
        if IsRunning Xorg || IsRunning X; then ANSSI_SVC="${ANSSI_SVC} serveur-X"; fi
        if IsRunning dhclient || IsRunning dhcpcd; then AnssiDetail "client DHCP actif (a justifier sur un serveur)"; fi
        if [ -n "${ANSSI_SVC}" ]; then
            AnssiEnd FAIL "Services generalement inutiles sur un serveur :${ANSSI_SVC}"
        else
            AnssiEnd MANUAL "Aucun service courant superflu detecte ; verifier la liste (systemctl list-units --type service)"
        fi
    fi

    if AnssiBegin R63 I L YES "Desactiver les fonctionnalites non essentielles"; then
        ANSSI_FEAT=""
        if command -v sshd > /dev/null 2>&1 || [ -x /usr/sbin/sshd ]; then
            ANSSI_SSHD=$(command -v sshd 2> /dev/null || echo /usr/sbin/sshd)
            ANSSI_SSHT=$(${ANSSI_SSHD} -T 2> /dev/null)
            if [ -n "${ANSSI_SSHT}" ]; then
                echo "${ANSSI_SSHT}" | grep -Eq '^allowtcpforwarding (yes|all|local|remote)' && ANSSI_FEAT="${ANSSI_FEAT} ssh:AllowTcpForwarding"
                echo "${ANSSI_SSHT}" | grep -q '^x11forwarding yes' && ANSSI_FEAT="${ANSSI_FEAT} ssh:X11Forwarding"
                echo "${ANSSI_SSHT}" | grep -q '^allowagentforwarding yes' && ANSSI_FEAT="${ANSSI_FEAT} ssh:AllowAgentForwarding"
                echo "${ANSSI_SSHT}" | grep -Eq '^permittunnel (yes|point-to-point|ethernet)' && ANSSI_FEAT="${ANSSI_FEAT} ssh:PermitTunnel"
            fi
        fi
        if AnssiConf ${ROOTDIR}etc/apache2/*.conf ${ROOTDIR}etc/apache2/sites-enabled/* ${ROOTDIR}etc/httpd/conf/*.conf ${ROOTDIR}etc/httpd/conf.d/*.conf | grep -Ei '^Options[[:space:]]' | grep -Eiv '\-Indexes' | grep -Eiq '(\+|[[:space:]])Indexes'; then
            ANSSI_FEAT="${ANSSI_FEAT} apache:Indexes"
        fi
        if AnssiConf ${ROOTDIR}etc/nginx/nginx.conf ${ROOTDIR}etc/nginx/conf.d/*.conf ${ROOTDIR}etc/nginx/sites-enabled/* | grep -Eiq '^autoindex[[:space:]]+on'; then
            ANSSI_FEAT="${ANSSI_FEAT} nginx:autoindex"
        fi
        if [ -n "${ANSSI_FEAT}" ]; then
            AnssiEnd FAIL "Fonctionnalites potentiellement inutiles actives :${ANSSI_FEAT}"
        else
            AnssiEnd MANUAL "Aucune fonctionnalite a risque connue detectee ; revoir la configuration des services (SMTP, NTP, DNS...)"
        fi
    fi

    if AnssiBegin R64 R L YES "Configurer les privileges des services"; then
        ANSSI_NCAP="?"
        if [ -n "${GETCAPBINARY:-}" ]; then
            ANSSI_NCAP=$(${GETCAPBINARY} -r /usr/bin /usr/sbin /usr/local/bin /usr/local/sbin /usr/lib /usr/libexec 2> /dev/null | wc -l | tr -d ' ')
        fi
        ANSSI_NROOT=$(echo "${ANSSI_LISTEN}" | awk 'NF>0 { print $3 }' | sort -u | wc -l | tr -d ' ')
        AnssiEnd MANUAL "${ANSSI_NCAP} executable(s) avec capabilities ; ${ANSSI_NROOT} processus en ecoute reseau : analyser les privileges de chacun"
    fi

    if AnssiBegin R65 R M NO "Cloisonner les services"; then
        if command -v systemd-analyze > /dev/null 2>&1 && [ ${HAS_SYSTEMD:-0} -eq 1 ]; then
            ANSSI_SEC=$(systemd-analyze security --no-pager 2> /dev/null)
            ANSSI_UNSAFE=$(echo "${ANSSI_SEC}" | awk '$(NF-1)=="UNSAFE" || $NF ~ /UNSAFE/ { print $1 }' | grep -c '\.service')
            ANSSI_EXPOSED=$(echo "${ANSSI_SEC}" | awk '$(NF-1)=="EXPOSED" || $NF ~ /EXPOSED/ { print $1 }' | grep -c '\.service')
            ANSSI_TOTAL=$(echo "${ANSSI_SEC}" | grep -c '\.service')
            if [ ${ANSSI_TOTAL} -eq 0 ]; then
                AnssiEnd MANUAL "systemd-analyze security n'a retourne aucun service"
            elif [ ${ANSSI_UNSAFE} -gt 0 ]; then
                AnssiEnd FAIL "${ANSSI_UNSAFE}/${ANSSI_TOTAL} service(s) UNSAFE, ${ANSSI_EXPOSED} EXPOSED (systemd-analyze security)"
            elif [ ${ANSSI_EXPOSED} -gt 0 ]; then
                AnssiEnd PARTIAL "${ANSSI_EXPOSED}/${ANSSI_TOTAL} service(s) EXPOSED (systemd-analyze security)"
            else
                AnssiEnd OK "${ANSSI_TOTAL} service(s) cloisonne(s)"
            fi
        else
            AnssiEnd MANUAL "Verifier le cloisonnement des services (namespaces, seccomp, cgroups)"
        fi
    fi

    if AnssiBegin R66 E L NO "Durcir les composants de cloisonnement"; then
        ANSSI_CT=""
        for ANSSI_B in dockerd containerd podman lxc-start libvirtd qemu-system-x86_64 crun runc; do
            if command -v ${ANSSI_B} > /dev/null 2>&1; then ANSSI_CT="${ANSSI_CT} ${ANSSI_B}"; fi
        done
        if [ -n "${ANSSI_CT}" ]; then AnssiEnd MANUAL "Composants de cloisonnement a durcir :${ANSSI_CT}"; else AnssiEnd NA "Aucun moteur de conteneurs ou de virtualisation detecte"; fi
    fi

    if AnssiBegin R67 I L YES "Securiser les authentifications distantes par PAM"; then
        ANSSI_REMOTE=$(echo "${ANSSI_PAM}" | grep -Eo 'pam_(ldap|sss|krb5|radius[a-z_]*|mysql|winbind|pgsql)\.so' | sort -u | tr '\n' ' ')
        if [ -z "${ANSSI_REMOTE}" ]; then
            AnssiEnd NA "Aucune authentification distante via PAM"
        else
            AnssiLdapCheck
            case "${ANSSI_REMOTE}" in
                *radius*|*mysql*|*pgsql*) AnssiEnd MANUAL "Modules ${ANSSI_REMOTE}: verifier le chiffrement et l'authentification du serveur" ;;
                *)
                    if [ -n "${ANSSI_LDAP_BAD}" ]; then AnssiEnd FAIL "Modules ${ANSSI_REMOTE}: ${ANSSI_LDAP_BAD}"
                    else AnssiEnd OK "Modules ${ANSSI_REMOTE}: canal chiffre et serveur authentifie"; fi
                ;;
            esac
        fi
    fi

    if AnssiBegin R68 M L YES "Proteger les mots de passe stockes"; then
        AnssiResetCounts
        if [ ! -r ${ROOTDIR}etc/shadow ]; then AnssiBad "/etc/shadow illisible"; fi
        ANSSI_WEAK=$(awk -F: '$2 !~ /^[!*]/ && $2!="" && $2 !~ /^\$(y|gy|7|6|2[aby])\$/ { print $1 }' ${ROOTDIR}etc/shadow 2> /dev/null | tr '\n' ' ')
        ANSSI_INPASSWD=$(awk -F: '$2!="x" && $2!="*" && $2!="!" && $2!="" { print $1 }' ${ROOTDIR}etc/passwd 2> /dev/null | tr '\n' ' ')
        ANSSI_ENC=$(AnssiConf ${ROOTDIR}etc/login.defs | awk '$1=="ENCRYPT_METHOD" { print $2 }')
        if [ -n "${ANSSI_WEAK}" ]; then AnssiBad "empreintes faibles (MD5/DES/SHA-256) : ${ANSSI_WEAK}"; else ANSSI_OKC=$((ANSSI_OKC + 1)); fi
        if [ -n "${ANSSI_INPASSWD}" ]; then AnssiBad "empreintes dans /etc/passwd : ${ANSSI_INPASSWD}"; else ANSSI_OKC=$((ANSSI_OKC + 1)); fi
        case "${ANSSI_ENC}" in
            YESCRYPT|SHA512|"") ANSSI_OKC=$((ANSSI_OKC + 1)) ;;
            *) AnssiBad "ENCRYPT_METHOD ${ANSSI_ENC} dans login.defs" ;;
        esac
        AnssiEnd $(AnssiStatusFromCounts) "${ANSSI_BADLIST:-empreintes yescrypt/SHA-512}"
    fi

    if AnssiBegin R69 I L YES "Securiser les acces aux bases utilisateur distantes"; then
        case " ${ANSSI_NSS_PASSWD} " in
            *" nis "*|*" nisplus "*|*" compat "*)
                if echo " ${ANSSI_NSS_PASSWD} " | grep -Eq ' nis(plus)? '; then AnssiEnd FAIL "NSS utilise NIS (aucune protection du canal)"; else AnssiEnd MANUAL "NSS en mode compat : verifier l'usage eventuel de NIS"; fi
            ;;
            *" ldap "*|*" sss "*)
                AnssiLdapCheck
                if [ -n "${ANSSI_LDAP_BAD}" ]; then AnssiEnd FAIL "${ANSSI_LDAP_BAD}"
                elif [ ${ANSSI_LDAP_SEEN} -eq 1 ]; then AnssiEnd OK "Annuaire interroge via un canal TLS authentifie"
                else AnssiEnd MANUAL "Configuration de l'annuaire illisible"; fi
            ;;
            *" winbind "*) AnssiEnd MANUAL "NSS via winbind : verifier la signature/chiffrement SMB" ;;
            *) AnssiEnd NA "Bases utilisateur locales uniquement" ;;
        esac
    fi

    if AnssiBegin R70 I L YES "Separer comptes systeme et administrateur d'annuaire"; then
        ANSSI_BIND=$(AnssiConf ${ROOTDIR}etc/nslcd.conf ${ROOTDIR}etc/ldap.conf ${ROOTDIR}etc/pam_ldap.conf ${ROOTDIR}etc/libnss-ldap.conf ${ROOTDIR}etc/sssd/sssd.conf | grep -Ei '^(binddn|rootbinddn|rootpwmoddn|ldap_default_bind_dn)' )
        if [ -z "${ANSSI_BIND}" ]; then
            case " ${ANSSI_NSS_PASSWD} " in
                *" ldap "*|*" sss "*) AnssiEnd MANUAL "Annuaire utilise : verifier le compte de consultation" ;;
                *) AnssiEnd NA "Pas d'annuaire distant" ;;
            esac
        elif echo "${ANSSI_BIND}" | grep -Eiq 'cn=(admin|administrator|manager|root|directory manager)'; then
            AnssiEnd FAIL "Un compte d'administration de l'annuaire est utilise par NSS/PAM"
        else
            AnssiEnd OK "Compte de consultation dedie"
        fi
    fi

    if AnssiBegin R71 R L YES "Mettre en place un systeme de journalisation"; then
        ANSSI_LOGD=""
        # Process names limited to 15 characters (systemd-journald -> systemd-journal)
        for ANSSI_ITEM in rsyslog:rsyslogd syslog-ng:syslog-ng syslog:syslogd systemd-journald:systemd-journal; do
            if AnssiServiceActive "${ANSSI_ITEM%%:*}" "${ANSSI_ITEM#*:}"; then ANSSI_LOGD="${ANSSI_LOGD} ${ANSSI_ITEM%%:*}"; fi
        done
        ANSSI_REMOTE=0
        if AnssiConf ${ROOTDIR}etc/rsyslog.conf ${ROOTDIR}etc/rsyslog.d/*.conf | grep -Eq '@@?[A-Za-z0-9\[]|omfwd|omrelp'; then ANSSI_REMOTE=1; fi
        if AnssiConf ${ROOTDIR}etc/syslog-ng/syslog-ng.conf ${ROOTDIR}etc/syslog-ng/conf.d/*.conf | grep -Eq '(network|tcp|udp|syslog)[[:space:]]*\('; then ANSSI_REMOTE=1; fi
        if AnssiServiceActive systemd-journal-upload; then ANSSI_REMOTE=1; fi
        if [ -z "${ANSSI_LOGD}" ]; then
            AnssiEnd FAIL "Aucun service de journalisation actif"
        elif [ ${ANSSI_REMOTE} -eq 1 ]; then
            AnssiEnd OK "Journalisation locale (${ANSSI_LOGD# }) et export distant configures"
        else
            AnssiEnd PARTIAL "Journalisation locale uniquement (${ANSSI_LOGD# }) : pas de centralisation des journaux"
        fi
    fi

    if AnssiBegin R72 R L YES "Journaux d'activite de service dedies"; then
        ANSSI_LOGRW=$(${FINDBINARY} ${ROOTDIR}var/log -xdev -type f \( -perm -0002 -o -perm -0004 \) ! -name wtmp ! -name 'wtmp.*' ! -name lastlog ! -name 'lastlog*' ! -name utmp 2> /dev/null | head -n 10 | tr '\n' ' ')
        if [ -n "${ANSSI_LOGRW}" ]; then
            AnssiEnd FAIL "Journaux lisibles ou modifiables par tous : ${ANSSI_LOGRW}"
        else
            AnssiEnd MANUAL "Journaux non accessibles a tous ; verifier qu'ils sont dedies par service et non modifiables par le service"
        fi
    fi

    if AnssiBegin R73 R L YES "Journaliser l'activite systeme avec auditd"; then
        if ! IsRunning auditd; then
            AnssiEnd FAIL "auditd n'est pas actif"
        else
            if [ -n "${AUDITCTLBINARY:-}" ]; then
                ANSSI_RULES=$(${AUDITCTLBINARY} -l 2> /dev/null)
                ANSSI_ENABLED=$(${AUDITCTLBINARY} -s 2> /dev/null | awk '$1=="enabled" { print $2 }')
            else
                ANSSI_RULES=$(AnssiConf ${ROOTDIR}etc/audit/audit.rules ${ROOTDIR}etc/audit/rules.d/*.rules)
                ANSSI_ENABLED=$(echo "${ANSSI_RULES}" | grep -q '^-e 2' && echo 2)
            fi
            AnssiResetCounts
            if echo "${ANSSI_RULES}" | grep -Eq 'insmod|modprobe|kmod|init_module'; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "chargement de modules"; fi
            if echo "${ANSSI_RULES}" | grep -Eq '\-w /etc/? .*-p [rx]*wa|dir=/etc'; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "modifications de /etc"; fi
            if echo "${ANSSI_RULES}" | grep -q 'mount'; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "mount/umount"; fi
            if echo "${ANSSI_RULES}" | grep -q 'ptrace'; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "ptrace"; fi
            if [ "${ANSSI_ENABLED}" = "2" ]; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "configuration non verrouillee (-e 2)"; fi
            AnssiEnd $(AnssiStatusFromCounts) "auditd actif ; regles manquantes : ${ANSSI_BADLIST:-aucune}"
        fi
    fi

    # @data: ANSSI_MTA
    ANSSI_MTA=0
    if [ -x /usr/sbin/sendmail -o -x /usr/lib/sendmail ] || command -v postfix > /dev/null 2>&1 || command -v exim > /dev/null 2>&1 || command -v exim4 > /dev/null 2>&1; then ANSSI_MTA=1; fi

    if AnssiBegin R74 I L NO "Durcir le service de messagerie locale"; then
        ANSSI_SMTP=$(echo "${ANSSI_LISTEN_EXT}" | awk '$1=="tcp" && $2 ~ /:(25|465|587)$/ { print $2 "(" $3 ")" }' | tr '\n' ' ')
        if [ -n "${ANSSI_SMTP}" ]; then
            AnssiEnd FAIL "Service de messagerie en ecoute hors boucle locale : ${ANSSI_SMTP}"
        elif [ ${ANSSI_MTA} -eq 1 ]; then
            AnssiEnd OK "Messagerie limitee a la boucle locale"
        else
            AnssiEnd NA "Aucun service de messagerie"
        fi
    fi

    if AnssiBegin R75 I L NO "Alias de messagerie des comptes de service"; then
        if [ ${ANSSI_MTA} -eq 0 ]; then
            AnssiEnd NA "Aucun service de messagerie"
        elif AnssiConf ${ROOTDIR}etc/aliases ${ROOTDIR}etc/mail/aliases | grep -Eq '^root[[:space:]]*:'; then
            AnssiEnd OK "Alias root defini"
        else
            AnssiEnd FAIL "Pas d'alias pour root dans /etc/aliases"
        fi
    fi

    # @data: ANSSI_FIM
    ANSSI_FIM=""
    for ANSSI_B in aide tripwire samhain ossec-control wazuh-control; do
        if command -v ${ANSSI_B} > /dev/null 2>&1 || [ -x /var/ossec/bin/${ANSSI_B} ]; then ANSSI_FIM="${ANSSI_FIM} ${ANSSI_B}"; fi
    done

    if AnssiBegin R76 E L YES "Sceller et verifier l'integrite des fichiers"; then
        if [ -z "${ANSSI_FIM}" ]; then
            AnssiEnd FAIL "Aucun outil de scellement (AIDE, Tripwire, Samhain...)"
        else
            AnssiResetCounts
            case "${ANSSI_FIM}" in
                *aide*)
                    if ls ${ROOTDIR}var/lib/aide/aide.db* > /dev/null 2>&1; then ANSSI_OKC=$((ANSSI_OKC + 1)); else AnssiBad "base AIDE non initialisee"; fi
                    if grep -rqs aide ${ROOTDIR}etc/cron* ${ROOTDIR}var/spool/cron 2> /dev/null || AnssiUnitEnabled aidecheck.timer || AnssiUnitEnabled dailyaidecheck.timer || AnssiUnitEnabled aide-check.timer; then
                        ANSSI_OKC=$((ANSSI_OKC + 1))
                    else
                        AnssiBad "verification periodique non planifiee"
                    fi
                ;;
                *) ANSSI_OKC=1 ;;
            esac
            AnssiEnd $(AnssiStatusFromCounts) "Outil :${ANSSI_FIM}; ${ANSSI_BADLIST:-base et planification presentes}"
        fi
    fi

    if AnssiBegin R77 E L YES "Proteger la base de donnees des scelles"; then
        if [ -z "${ANSSI_FIM}" ]; then
            AnssiEnd FAIL "Aucun outil de scellement"
        else
            AnssiEnd MANUAL "Verifier que la base de scellement est signee (cle non stockee en clair) ou stockee hors de la machine"
        fi
    fi

    if AnssiBegin R78 R L NO "Cloisonner les services reseau"; then
        ANSSI_N=$(echo "${ANSSI_LISTEN_EXT}" | awk 'NF>0 { print $3 }' | sort -u | wc -l | tr -d ' ')
        AnssiEnd MANUAL "${ANSSI_N} service(s) reseau exposes : verifier qu'ils sont heberges dans des environnements distincts"
    fi

    if AnssiBegin R79 I L NO "Durcir et surveiller les services exposes"; then
        ANSSI_EXP=$(echo "${ANSSI_LISTEN_EXT}" | awk 'NF>0 { print $3 }' | sort -u | tr '\n' ' ')
        AnssiEnd MANUAL "Services exposes a durcir et surveiller : ${ANSSI_EXP:-aucun}"
    fi

    if AnssiBegin R80 M L NO "Reduire la surface d'attaque des services reseau"; then
        if [ -z "${SSBINARY:-}" ]; then
            AnssiEnd MANUAL "ss absent : lister les services en ecoute"
        elif [ -z "${ANSSI_LISTEN_WILD}" ]; then
            AnssiEnd OK "Aucun service en ecoute sur toutes les interfaces"
        else
            AnssiEnd MANUAL "En ecoute sur toutes les interfaces (a restreindre) : $(echo "${ANSSI_LISTEN_WILD}" | awk '{ print $1 "/" $2 "(" $3 ")" }' | sort -u | tr '\n' ' ')"
        fi
    fi
#
#################################################################################
#
# MIRE scoring
#
#################################################################################
#
    # Counters S_<level>_<status>
    eval "$(awk -F'|' '{ c[$2 "," $3]++ }
        END {
            n = split("M I R E", L, " "); m = split("OK FAIL PARTIAL MANUAL NA SKIPPED EXCLUDED", S, " ")
            for (i = 1; i <= n; i++) for (j = 1; j <= m; j++) printf "S_%s_%s=%d\n", L[i], S[j], c[L[i] "," S[j]] + 0
        }' "${ANSSI_RESULTS}")"

    # Text progress bar: AnssiBar <percentage>
    AnssiBar() {
        ANSSI_FILL=$(( $1 / 5 )); ANSSI_B=""; ANSSI_I=0
        while [ ${ANSSI_I} -lt 20 ]; do
            if [ ${ANSSI_I} -lt ${ANSSI_FILL} ]; then ANSSI_B="${ANSSI_B}#"; else ANSSI_B="${ANSSI_B}."; fi
            ANSSI_I=$((ANSSI_I + 1))
        done
        echo "${ANSSI_B}"
    }

    AnssiPctColor() {
        if [ $1 -ge 100 ]; then echo "${C_GREEN}"; elif [ $1 -ge 50 ]; then echo "${C_YELLOW}"; else echo "${C_RED}"; fi
    }

    ANSSI_ACHIEVED=""; ANSSI_ACHIEVED_NUM=0; ANSSI_CHAIN=1
    C_OK=0; C_BAD=0; C_MANUAL=0; C_SKIP=0
    ANSSI_JSON_LEVELS=""

    if [ ${OPT_QUIET} -le 1 ]; then
        echo ""
        echo "${C_BOLD}Synthese MIRE${C_RESET}"
        echo "  Niveau              Conf  NonC  Part  AVer   N/A  Ign.  Excl   Score  Cumule"
        echo "  ------------------  ----  ----  ----  ----  ----  ----  ----  ------  ------------------------------"
    fi

    for ANSSI_L in M I R E; do
        eval "S_OK=\${S_${ANSSI_L}_OK}; S_FAIL=\${S_${ANSSI_L}_FAIL}; S_PARTIAL=\${S_${ANSSI_L}_PARTIAL}; S_MANUAL=\${S_${ANSSI_L}_MANUAL}"
        eval "S_NA=\${S_${ANSSI_L}_NA}; S_SKIPPED=\${S_${ANSSI_L}_SKIPPED}; S_EXCLUDED=\${S_${ANSSI_L}_EXCLUDED}"
        case ${ANSSI_L} in M) ANSSI_LN="Minimal" ;; I) ANSSI_LN="Intermediaire" ;; R) ANSSI_LN="Renforce" ;; E) ANSSI_LN="Eleve" ;; esac

        # Score of the level alone
        ANSSI_AUTO=$((S_OK + S_FAIL + S_PARTIAL))
        if [ ${ANSSI_AUTO} -gt 0 ]; then ANSSI_PCT=$((S_OK * 100 / ANSSI_AUTO)); else ANSSI_PCT=100; fi

        # Cumulative score (M .. level)
        C_OK=$((C_OK + S_OK)); C_BAD=$((C_BAD + S_FAIL + S_PARTIAL)); C_MANUAL=$((C_MANUAL + S_MANUAL)); C_SKIP=$((C_SKIP + S_SKIPPED))
        if [ $((C_OK + C_BAD)) -gt 0 ]; then ANSSI_CPCT=$((C_OK * 100 / (C_OK + C_BAD))); else ANSSI_CPCT=100; fi

        # Level reached: no deviation and no unassessed check from M
        ANSSI_REACHED=0
        if [ -z "${OPT_ONLY}" -a ${ANSSI_CHAIN} -eq 1 -a ${C_BAD} -eq 0 -a ${C_SKIP} -eq 0 ]; then
            ANSSI_REACHED=1; ANSSI_ACHIEVED="${ANSSI_L}"; ANSSI_ACHIEVED_NUM=$(AnssiLevelNum ${ANSSI_L})
        else
            ANSSI_CHAIN=0
        fi

        # Remember the cumulative values of the target level
        if [ "${ANSSI_L}" = "${ANSSI_TARGET}" ]; then
            T_PCT=${ANSSI_CPCT}; T_OK=${C_OK}; T_BAD=${C_BAD}; T_MANUAL=${C_MANUAL}; T_SKIP=${C_SKIP}
        fi

        if [ ${OPT_QUIET} -le 1 ]; then
            ANSSI_MARK=" "; if [ "${ANSSI_L}" = "${ANSSI_TARGET}" ]; then ANSSI_MARK="*"; fi
            if [ ${ANSSI_AUTO} -gt 0 ]; then ANSSI_PCTS="$(AnssiPctColor ${ANSSI_PCT})$(printf '%5d%%' ${ANSSI_PCT})${C_RESET}"; else ANSSI_PCTS="     -"; fi
            printf '%s %s %-16s  %4d  %4d  %4d  %4d  %4d  %4d  %4d  %s  %s%s%s %3d%%\n' \
                "${ANSSI_MARK}" "${ANSSI_L}" "${ANSSI_LN}" ${S_OK} ${S_FAIL} ${S_PARTIAL} ${S_MANUAL} ${S_NA} ${S_SKIPPED} ${S_EXCLUDED} \
                "${ANSSI_PCTS}" "$(AnssiPctColor ${ANSSI_CPCT})" "$(AnssiBar ${ANSSI_CPCT})" "${C_RESET}" ${ANSSI_CPCT}
        fi

        ANSSI_JSON_LEVELS="${ANSSI_JSON_LEVELS}${ANSSI_JSON_LEVELS:+,}
    \"${ANSSI_L}\": {\"name\": \"${ANSSI_LN}\", \"ok\": ${S_OK}, \"fail\": ${S_FAIL}, \"partial\": ${S_PARTIAL}, \"manual\": ${S_MANUAL}, \"na\": ${S_NA}, \"skipped\": ${S_SKIPPED}, \"excluded\": ${S_EXCLUDED}, \"score\": ${ANSSI_PCT}, \"cumulative_score\": ${ANSSI_CPCT}, \"reached\": $( [ ${ANSSI_REACHED} -eq 1 ] && echo true || echo false )}"
    done

    case "${ANSSI_ACHIEVED}" in
        M) ANSSI_ACHIEVED_NAME="Minimal" ;; I) ANSSI_ACHIEVED_NAME="Intermediaire" ;;
        R) ANSSI_ACHIEVED_NAME="Renforce" ;; E) ANSSI_ACHIEVED_NAME="Eleve" ;; *) ANSSI_ACHIEVED_NAME="aucun" ;;
    esac
    ANSSI_TARGET_REACHED=0
    if [ ${ANSSI_ACHIEVED_NUM} -ge ${ANSSI_TARGET_NUM} ]; then ANSSI_TARGET_REACHED=1; fi
    # Partial audit (--only): verdict on the selection only
    if [ -n "${OPT_ONLY}" -a ${T_BAD} -eq 0 -a ${T_SKIP} -eq 0 ]; then ANSSI_TARGET_REACHED=1; fi

    if [ ${OPT_QUIET} -le 1 ]; then
        echo "  (* niveau vise ; Score = niveau seul ; Cumule = M jusqu'au niveau, controles automatiques)"
        echo ""
        if [ ${ANSSI_TARGET_REACHED} -eq 1 ]; then
            ANSSI_VERDICT="${C_GREEN}ATTEINT${C_RESET}"
        else
            ANSSI_VERDICT="${C_RED}NON ATTEINT${C_RESET}"
        fi
        echo "  Niveau vise          : ${ANSSI_TARGET} ${ANSSI_TARGET_NAME} - ${T_OK}/$((T_OK + T_BAD)) conformes (${T_PCT}%) -> ${ANSSI_VERDICT}"
        if [ -n "${OPT_ONLY}" ]; then
            echo "  ${C_BOLD}Niveau MIRE atteint  : non calcule (audit partiel --only :${OPT_ONLY% })${C_RESET}"
        elif [ -n "${ANSSI_ACHIEVED}" ]; then
            echo "  ${C_BOLD}Niveau MIRE atteint  : ${ANSSI_ACHIEVED} - ${ANSSI_ACHIEVED_NAME} ($(AnssiMarking ${ANSSI_ACHIEVED}))${C_RESET}"
        else
            echo "  ${C_BOLD}Niveau MIRE atteint  : aucun (le niveau Minimal n'est pas atteint)${C_RESET}"
        fi
        if [ -n "${ANSSI_CONTAINER}" ]; then
            echo "  ${C_YELLOW}Conteneur (${ANSSI_CONTAINER})     : niveau calcule sur le perimetre du conteneur ; l'hote (noyau, demarrage) est a auditer separement${C_RESET}"
        fi
        if [ ${T_MANUAL} -gt 0 ]; then
            echo "  Sous reserve de      : ${T_MANUAL} recommandation(s) A VERIFIER manuellement jusqu'au niveau ${ANSSI_TARGET}"
        fi
        if [ ${T_SKIP} -gt 0 ]; then
            echo "  ${C_YELLOW}Non evalues          : ${T_SKIP} controle(s) IGNORE(s) jusqu'au niveau ${ANSSI_TARGET} (relancer en root, sans --fast)${C_RESET}"
        fi

        # Deviations to handle first: lowest level first
        ANSSI_GAPS=$(awk -F'|' -v t=${ANSSI_TARGET_NUM} '
            BEGIN { o["M"] = 1; o["I"] = 2; o["R"] = 3; o["E"] = 4 }
            ($3 == "FAIL" || $3 == "PARTIAL") && o[$2] <= t { print o[$2] "|" $1 "|" $2 "|" $4 }' "${ANSSI_RESULTS}" | sort -t'|' -k1,1n -k2.2n)
        if [ -n "${ANSSI_GAPS}" ]; then
            echo ""
            echo "  Ecarts a corriger pour atteindre le niveau ${ANSSI_TARGET} (par priorite MIRE) :"
            echo "${ANSSI_GAPS}" | awk -F'|' '{ printf "    %-4s (%s) %s\n", $2, $3, $4 }'
        fi
    fi
#
#################################################################################
#
# JSON and HTML export
#
#   Rich JSON: for each recommendation, result, findings, guide text,
#   rationale, check method, exact source code of the check (read back from this
#   script), remediation and limitations. The awk program, the knowledge base and
#   the HTML template are stored at the end of the file, after the script exits.
#
#################################################################################
#
    AnssiJsonEsc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }
    AnssiJsonList() { ANSSI_JL=""; for ANSSI_X in $1; do ANSSI_JL="${ANSSI_JL}${ANSSI_JL:+, }\"${ANSSI_X}\""; done; printf '[%s]' "${ANSSI_JL}"; }
    AnssiJsonBool() { if [ "$1" = "1" ]; then printf 'true'; else printf 'false'; fi; }
    # End-of-file block: AnssiTail AWK|HTML
    AnssiTail() { sed -n "/^#__ANSSI_$1_BEGIN__\$/,/^#__ANSSI_$1_END__\$/p" "${ANSSI_SELF}" | sed '1d;$d'; }

    if [ -n "${OPT_JSON}" -o -n "${OPT_HTML}" ]; then
        ANSSI_JSON_FILE="${ANSSI_TMPDIR}/report.json"
        {
            cat <<EOF
{
  "tool": "BP028_checker.sh",
  "version": "${ANSSI_VERSION}",
  "schema": 3,
  "languages": ["fr", "en"],
  "guide": "${ANSSI_GUIDE}",
  "guide_title": "Recommandations de configuration d'un systeme GNU/Linux (ANSSI, 03/10/2022)",
  "guide_en": "ANSSI-BP-028-EN v2.0",
  "guide_title_en": "Configuration recommendations of a GNU/Linux system (ANSSI, 03/10/2022)",
  "script_file": "$(AnssiJsonEsc "${ANSSI_PROG}")",
  "host": "$(AnssiJsonEsc "${ANSSI_HOST}")",
  "os": "$(AnssiJsonEsc "${ANSSI_OSNAME:-Linux}")",
  "kernel": "$(AnssiJsonEsc "${ANSSI_KREL}")",
  "arch": "${ANSSI_ARCH}",
  "date": "${ANSSI_DATE}",
  "root": $(AnssiJsonBool ${ANSSI_IS_ROOT}),
  "container": $( [ -n "${ANSSI_CONTAINER}" ] && echo "\"${ANSSI_CONTAINER}\"" || echo null ),
  "options": {"fast": $(AnssiJsonBool ${OPT_FAST}), "exclude": $(AnssiJsonList "${OPT_EXCLUDE}"), "only": $(AnssiJsonList "${OPT_ONLY}"), "scan_home": $(AnssiJsonBool "${ANSSI_SCAN_HOME}"), "scan_paths": "$(AnssiJsonEsc "${ANSSI_SCAN_PATHS}")", "kernel_config": "$(AnssiJsonEsc "${ANSSI_KCONFIG_SRC:-}")"},
  "target_level": "${ANSSI_TARGET}",
  "partial_audit": $( [ -n "${OPT_ONLY}" ] && echo true || echo false ),
  "target_reached": $(AnssiJsonBool ${ANSSI_TARGET_REACHED}),
  "target_cumulative_score": ${T_PCT},
  "target_manual_checks": ${T_MANUAL},
  "target_skipped_checks": ${T_SKIP},
  "achieved_level": $( [ -n "${ANSSI_ACHIEVED}" ] && echo "\"${ANSSI_ACHIEVED}\"" || echo null ),
  "levels": {${ANSSI_JSON_LEVELS}
  },
EOF
            ANSSI_AWK_OK=0
            if [ ${ANSSI_RICH} -eq 1 ]; then
                AnssiTail AWK > "${ANSSI_TMPDIR}/enrich.awk"
                if awk -v results="${ANSSI_RESULTS}" -f "${ANSSI_TMPDIR}/enrich.awk" "${ANSSI_SELF}" > "${ANSSI_TMPDIR}/results.json" 2> "${ANSSI_TMPDIR}/awk.err"; then
                    ANSSI_AWK_OK=1; cat "${ANSSI_TMPDIR}/results.json"
                else
                    LogText "rich report failed: $(cat "${ANSSI_TMPDIR}/awk.err")"
                fi
            fi
            if [ ${ANSSI_AWK_OK} -eq 0 ]; then
                # Fallback: results only (script read from a pipe, awk failure...)
                awk -F'|' '
                    function esc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return s }
                    BEGIN { m["M"] = "M . . ."; m["I"] = "M I . ."; m["R"] = "M I R ."; m["E"] = "M I R E"; printf "  \"results\": [\n" }
                    { printf "%s    {\"id\": \"%s\", \"level\": \"%s\", \"mire\": \"%s\", \"status\": \"%s\", \"title\": \"%s\", \"chapter\": \"%s\", \"details\": \"%s\"}", (NR > 1 ? ",\n" : ""), $1, $2, m[$2], $3, esc($4), esc($5), esc($6) }
                    END { printf "\n  ]" }' "${ANSSI_RESULTS}"
            fi
            printf '\n}\n'
        } > "${ANSSI_JSON_FILE}"

        if [ -n "${OPT_JSON}" ]; then
            if [ "${OPT_JSON}" = "-" ]; then
                cat "${ANSSI_JSON_FILE}"
            else
                cp "${ANSSI_JSON_FILE}" "${OPT_JSON}" 2> /dev/null || Die "ecriture impossible : ${OPT_JSON}"
                if [ ${OPT_QUIET} -le 1 ]; then echo ""; echo "  Rapport JSON : ${OPT_JSON}"; fi
            fi
        fi
        if [ -n "${OPT_HTML}" ]; then
            # Data inserted into a <script type="application/json"> block: neutralise "</" and "<!--"
            sed -e 's#</#<\\/#g' -e 's#<!--#\\u003c!--#g' "${ANSSI_JSON_FILE}" > "${ANSSI_TMPDIR}/report.safe.json"
            AnssiTail HTML | awk -v data="${ANSSI_TMPDIR}/report.safe.json" '$0 == "__ANSSI_DATA__" { while ((getline l < data) > 0) print l; next } { print }' > "${OPT_HTML}" 2> /dev/null \
                || Die "ecriture impossible : ${OPT_HTML}"
            if [ ${OPT_QUIET} -le 1 ]; then
                if [ -z "${OPT_JSON}" ]; then echo ""; fi
                echo "  Rapport HTML : ${OPT_HTML}"
            fi
        fi
    fi

    if [ ${ANSSI_TARGET_REACHED} -eq 1 ]; then exit 0; else exit 1; fi

#
# End of executed code. What follows is an inert resource (a here-document never read
# by the shell, since the script has exited above), read back by the JSON/HTML report.
: <<'__ANSSI_TAIL__'
#__ANSSI_AWK_BEGIN__
# Rich report: reads the script itself (code of the checks, knowledge base),
# then the results file (-v results=...), and outputs the JSON members
# "results", "code_helpers" and "code_data". English texts (en.* keys) go into
# results[].i18n.en.
function esc(s) {
    gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, "\\t", s); gsub(/\r/, "", s); gsub(/\n/, "\\n", s)
    gsub(/[\001-\010\013\014\016-\037]/, "", s)
    return s
}
function q(s) { return "\"" esc(s) "\"" }
function src(a, b,    i, t) { t = ""; for (i = a; i <= b; i++) t = t (i > a ? "\n" : "") L[i]; return t }
function uses(text, name) { return match(text, "(^|[^A-Za-z0-9_])" name "([^A-Za-z0-9_]|$)") }
function kb(id, k) { return ((id SUBSEP k) in KB) ? KB[id SUBSEP k] : "" }
function block(label, a, b) { return "{\"label\": " q(label) ", \"start\": " a ", \"end\": " b ", \"source\": " q(src(a, b)) "}" }
BEGIN {
    skip["AnssiBegin"] = 1; skip["AnssiEnd"] = 1; skip["AnssiRecord"] = 1; skip["AnssiDetail"] = 1
    skip["AnssiResetCounts"] = 1; skip["AnssiBad"] = 1; skip["LogText"] = 1; skip["Out"] = 1; skip["Die"] = 1; skip["CreateTempFile"] = 1
    lbl["M"] = "M . . ."; lbl["I"] = "M I . ."; lbl["R"] = "M I R ."; lbl["E"] = "M I R E"
}
{ L[NR] = $0 }
/^#__ANSSI_(KB|AWK|HTML)_BEGIN__$/ { tail = 1 }
/^#__ANSSI_KB_BEGIN__$/ { inkb = 1; next }
/^#__ANSSI_KB_END__$/ { inkb = 0; next }
inkb {
    if ($0 ~ /^#/) next
    if ($0 ~ /^@R[0-9]+$/) { cur = substr($0, 2); next }
    i = index($0, "="); if (i == 0 || cur == "") next
    k = substr($0, 1, i - 1); v = substr($0, i + 1); key = cur SUBSEP k
    if (key in KB) KB[key] = KB[key] "\n" v
    else {
        KB[key] = v
        if (k ~ /^note\./) NOTES[cur] = NOTES[cur] (NOTES[cur] == "" ? "" : " ") substr(k, 6)
        if (k ~ /^en\.note\./) NOTES_EN[cur] = NOTES_EN[cur] (NOTES_EN[cur] == "" ? "" : " ") substr(k, 9)
    }
    next
}
tail { next }
{
    # Data preparation blocks: "# @data: VAR VAR" up to the next empty line
    if (dopen && ($0 ~ /^[[:space:]]*$/ || $0 ~ /^#/ || $0 ~ /^    # @data: /)) { DE[dopen] = NR - 1; dopen = 0 }
    if ($0 ~ /^    # @data: /) { nd++; DS[nd] = NR; DV[nd] = substr($0, 14); dopen = nd }
    # Helper functions (4-space indentation)
    if (hopen != "" && $0 == "    }") { HE[hopen] = NR; hopen = "" }
    if ($0 ~ /^    [A-Za-z_][A-Za-z0-9_]*\(\) \{/) {
        name = $1; sub(/\(\).*/, "", name); HS[name] = NR; HN[++nh] = name
        if ($0 ~ /\}[[:space:]]*$/) HE[name] = NR; else hopen = name
    }
    # Checks
    if ($0 ~ /^    if AnssiBegin /) { id = $3; if (id ~ /^R[0-9]+$/) { CS[id] = NR; copen = id } }
    else if (copen != "" && $0 == "    fi") { CE[copen] = NR; copen = "" }
    # Loop shared by R15 to R27 and its table
    if ($0 ~ /^    while IFS=';' read -r ANSSI_KID/) { LS = NR; while (LS > 1 && L[LS - 1] ~ /^    # /) LS-- }
    if ($0 ~ /^    done 3<<EOF$/) { LE = NR; intable = 1; next }
    if (intable) { if ($0 == "EOF") { TE = NR; intable = 0 } else if ($0 ~ /^R[0-9]+;/) { split($0, a, ";"); ROW[a[1]] = NR } }
}
END {
    if (dopen) DE[dopen] = NR
    # Text of each function and of each data block
    for (h = 1; h <= nh; h++) { n = HN[h]; if (n in HE) HT[n] = src(HS[n], HE[n]) }
    for (d = 1; d <= nd; d++) DT[d] = src(DS[d], DE[d])

    printf "  \"results\": [\n"
    nr = 0
    while ((getline line < results) > 0) {
        nf = split(line, f, "|"); id = f[1]; lvl = f[2]; st = f[3]; title = f[4]; chap = f[5]; det = f[6]
        for (j = 7; j <= nf; j++) det = det "/" f[j]
        # Code of the check
        blocks = ""; text = ""
        if (id in CS) { blocks = block("Controle " id, CS[id], CE[id]); text = src(CS[id], CE[id]) }
        else if (id in ROW) {
            blocks = block("Boucle commune aux controles R15 a R27", LS, LE) ", " block("Ligne du tableau pour " id, ROW[id], ROW[id])
            text = src(LS, LE) "\n" L[ROW[id]]
        }
        # Functions and data used (transitive closure over 3 levels)
        split("", used); split("", dused); all = text
        for (pass = 1; pass <= 3; pass++) {
            for (h = 1; h <= nh; h++) { n = HN[h]; if (!(n in skip) && (n in HT) && !(n in used) && uses(all, n)) { used[n] = 1; all = all "\n" HT[n] } }
        }
        for (d = 1; d <= nd; d++) {
            m = split(DV[d], vs, " ")
            for (x = 1; x <= m; x++) if (index(all, "${" vs[x] "}") || index(all, "${" vs[x] ":") || index(all, "$" vs[x] " ")) { dused[d] = 1; break }
        }
        hl = ""; for (h = 1; h <= nh; h++) if (HN[h] in used) { hl = hl (hl == "" ? "" : ", ") q(HN[h]); HUSED[HN[h]] = 1 }
        dl = ""; for (d = 1; d <= nd; d++) if (d in dused) { dl = dl (dl == "" ? "" : ", ") q("D" d); DUSED[d] = 1 }
        # Findings: details split on "; "
        fl = ""; m = split(det, parts, "; ")
        for (x = 1; x <= m; x++) if (parts[x] != "") fl = fl (fl == "" ? "" : ", ") q(parts[x])
        # Guide boxes
        nl = ""; m = split(NOTES[id], nt, " ")
        for (x = 1; x <= m; x++) nl = nl (nl == "" ? "" : ", ") "{\"type\": " q(nt[x]) ", \"text\": " q(kb(id, "note." nt[x])) "}"
        printf "%s    {\"id\": %s, \"level\": %s, \"mire\": %s, \"status\": %s, \"title\": %s,\n", (nr++ ? ",\n" : ""), q(id), q(lvl), q(lbl[lvl]), q(st), q(title)
        printf "     \"chapter\": %s, \"details\": %s, \"findings\": [%s],\n", q(kb(id, "chapter") != "" ? kb(id, "chapter") : chap), q(det), fl
        printf "     \"guide\": {\"title\": %s, \"section\": %s, \"section_title\": %s, \"recommendation\": %s, \"notes\": [%s]},\n", q(kb(id, "title")), q(kb(id, "section")), q(kb(id, "section_title")), q(kb(id, "guide")), nl
        printf "     \"rationale\": %s, \"verification\": %s, \"remediation\": %s, \"remarks\": %s,\n", q(kb(id, "why")), q(kb(id, "check")), q(kb(id, "fix")), q(kb(id, "remark"))
        printf "     \"code\": {\"blocks\": [%s], \"helpers\": [%s], \"data\": [%s]}", blocks, hl, dl
        # English version (ANSSI-BP-028-EN guide and translation of the tool's texts)
        if (kb(id, "en.title") != "") {
            nl = ""; m = split(NOTES_EN[id], nt, " ")
            for (x = 1; x <= m; x++) nl = nl (nl == "" ? "" : ", ") "{\"type\": " q(nt[x]) ", \"text\": " q(kb(id, "en.note." nt[x])) "}"
            printf ",\n     \"i18n\": {\"en\": {\"title\": %s, \"chapter\": %s,\n", q(kb(id, "en.title")), q(kb(id, "en.chapter"))
            printf "       \"guide\": {\"title\": %s, \"section\": %s, \"section_title\": %s, \"recommendation\": %s, \"notes\": [%s]},\n", q(kb(id, "en.title")), q(kb(id, "section")), q(kb(id, "en.section_title")), q(kb(id, "en.guide")), nl
            printf "       \"rationale\": %s, \"verification\": %s, \"remediation\": %s, \"remarks\": %s}}", q(kb(id, "en.why")), q(kb(id, "en.check")), q(kb(id, "en.fix")), q(kb(id, "en.remark"))
        }
        printf "}"
    }
    printf "\n  ],\n  \"code_helpers\": {"
    c = 0
    for (h = 1; h <= nh; h++) { n = HN[h]; if (n in HUSED) printf "%s\n    %s: %s", (c++ ? "," : ""), q(n), block(n, HS[n], HE[n]) }
    printf "\n  },\n  \"code_data\": {"
    c = 0
    for (d = 1; d <= nd; d++) if (d in DUSED) printf "%s\n    %s: {\"vars\": %s, \"start\": %d, \"end\": %d, \"source\": %s}", (c++ ? "," : ""), q("D" d), q(DV[d]), DS[d], DE[d], q(DT[d])
    printf "\n  }"
}
#__ANSSI_AWK_END__
#__ANSSI_KB_BEGIN__
# Knowledge base: one @Rnn block per recommendation, repeatable keys (lines are concatenated).
# guide/note.*: text of the ANSSI-BP-028 v2.0 guide (Licence Ouverte v2.0, Etalab), "| " lines = code block.
# why/check/fix/remark: written for this tool (rationale, check method, remediation, limitations).
# en.* keys: English version. en.guide/en.note.*: text of the ANSSI-BP-028-EN guide (same licence);
# en.why/en.check/en.fix/en.remark: translation of the texts written for this tool.
@R1
title=Choisir et configurer son matériel
section=4.1
section_title=Support matériel
chapter=4. Configuration matérielle
guide=Il est conseillé d’appliquer les recommandations du support matériel mentionnées dans la note technique « Recommandations de configuration matérielle de postes clients et serveurs x86 » [2].
en.title=Choosing and configuring the hardware
en.section_title=Hardware support
en.chapter=4. Hardware configuration
en.guide=It is recommended to apply the configuration recommendations for hardware support mentioned in the technical note “Recommandations de configuration matérielle de postes clients et serveurs x86” [2].
why=Le matériel est la base de la confiance : fonctions de sécurité du processeur et du chipset (IOMMU, TPM, virtualisation), firmware maintenu, périphériques maîtrisés. Un défaut à ce niveau ne peut pas être compensé par le système d'exploitation.
check=Non vérifiable automatiquement : le choix et la configuration du matériel relèvent de l'achat et de l'intégration. Toujours « A VERIFIER ».
fix=Appliquer la note technique ANSSI « Recommandations de configuration matérielle de postes clients et serveurs x86 » : processeur avec IOMMU (VT-d / AMD-Vi), TPM 2.0, firmware à jour et supporté par le constructeur.
en.why=Hardware is the foundation of trust: security features of the CPU and chipset (IOMMU, TPM, virtualisation), maintained firmware, controlled peripherals. A weakness at this level cannot be compensated by the operating system.
en.check=Cannot be checked automatically: choosing and configuring hardware is a matter of procurement and integration. Always "TO CHECK".
en.fix=Apply the ANSSI technical note "Hardware configuration recommendations for x86 clients and servers": CPU with IOMMU (VT-d / AMD-Vi), TPM 2.0, up-to-date firmware supported by the vendor.
@R2
title=Configurer le BIOS/UEFI
section=4.2
section_title=BIOS/UEFI
chapter=4. Configuration matérielle
guide=Il est conseillé d’appliquer les recommandations de la configuration du BIOS/UEFI mentionnées dans la note technique « Recommandations de configuration matérielle de postes clients et serveurs x86 » [2].
en.title=Configuring the BIOS/UEFI
en.section_title=BIOS/UEFI
en.chapter=4. Hardware configuration
en.guide=It is recommended to apply the configuration recommendations for BIOS/UEFI mentioned in the technical note “Recommandations de configuration matérielle de postes clients et serveurs x86” [2].
why=Le BIOS/UEFI contrôle l'ordre de démarrage, le Secure Boot et les périphériques. Sans mot de passe administrateur, quiconque a accès à la console peut démarrer un autre système (clé USB, réseau) et contourner toutes les protections du système installé.
check=Non vérifiable depuis le système : la configuration du firmware n'est pas exposée de façon fiable à Linux. Toujours « A VERIFIER ».
fix=Dans le Setup du firmware : définir un mot de passe superviseur, désactiver ou protéger le démarrage USB/réseau (PXE), désactiver les périphériques inutiles, activer l'IOMMU et le TPM.
remark=Ce point conditionne R3, R5 et R6 : un Secure Boot ou une ligne de commande signée ne protègent rien si le firmware peut être reconfiguré librement.
en.why=The BIOS/UEFI controls the boot order, Secure Boot and peripherals. Without an administrator password, anyone with console access can boot another system (USB stick, network) and bypass every protection of the installed system.
en.check=Cannot be checked from the system: firmware settings are not reliably exposed to Linux. Always "TO CHECK".
en.fix=In the firmware Setup: set a supervisor password, disable or protect USB/network (PXE) boot, disable unused peripherals, enable the IOMMU and the TPM.
en.remark=This item underpins R3, R5 and R6: Secure Boot or a signed command line protect nothing if the firmware can be freely reconfigured.
@R3
title=Activer le démarrage sécurisé UEFI
section=4.3.1
section_title=Clés préchargées
chapter=4. Configuration matérielle
guide=Il est recommandé d’activer la configuration du démarrage sécurisé UEFI associée à la distribution.
en.title=Activating the UEFI secure boot
en.section_title=Preloaded keys
en.chapter=4. Hardware configuration
en.guide=It is recommended to apply the UEFI Secure Boot configuration of the distribution.
why=Le Secure Boot vérifie la signature de chaque binaire de la chaîne de démarrage (shim, chargeur, noyau). Il empêche l'exécution d'un chargeur ou d'un noyau modifié (bootkit).
check=1) Le répertoire /sys/firmware/efi existe-t-il ? Sinon, démarrage en mode BIOS (legacy) : NON CONFORME.
check=2) Lecture de la variable UEFI SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c dans /sys/firmware/efi/efivars : les 4 premiers octets sont les attributs, le 5e la valeur (1 = actif). Lecture avec od -j 4 -N 1.
check=3) Repli sur « mokutil --sb-state » si la variable est illisible ; sinon « A VERIFIER ».
fix=Activer le Secure Boot dans le firmware. Avec une distribution signée (Debian, Ubuntu, RHEL…), le shim officiel suffit. Sur Arch ou un noyau maison, enrôler ses propres clés (sbctl) et signer chargeur et noyau, ou une UKI.
remark=Le contrôle confirme seulement que le Secure Boot est actif : il ne dit pas quels binaires sont signés, ni par qui (voir R4).
en.why=Secure Boot verifies the signature of every binary in the boot chain (shim, bootloader, kernel). It prevents a modified bootloader or kernel (bootkit) from running.
en.check=1) Does /sys/firmware/efi exist? If not, the machine booted in BIOS (legacy) mode: NON-COMPLIANT.
en.check=2) The UEFI variable SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c is read from /sys/firmware/efi/efivars: the first 4 bytes are attributes, the 5th is the value (1 = enabled). Read with od -j 4 -N 1.
en.check=3) Falls back to "mokutil --sb-state" if the variable cannot be read; otherwise "TO CHECK".
en.fix=Enable Secure Boot in the firmware. With a signed distribution (Debian, Ubuntu, RHEL…), the official shim is enough. On Arch or a custom kernel, enrol your own keys (sbctl) and sign the bootloader and kernel, or a UKI.
en.remark=The check only confirms that Secure Boot is enabled: it does not tell which binaries are signed, nor by whom (see R4).
@R4
title=Remplacer les clés préchargées
section=4.3.2
section_title=Nouvelles clés
chapter=4. Configuration matérielle
guide=Il est recommandé de remplacer les clés préchargées dans l’UEFI par de nouvelles clés avec lesquelles seront signés :
guide=• le chargeur de démarrage et le noyau Linux ou
guide=• l’image du noyau Linux au format EFI.
note.Information=Pour protéger les paramètres de la ligne de commande du noyau détaillés au paragraphe 5.2 ou pour charger un noyau Linux reconstruit tel que détaillé au paragraphe 5.3, il est nécessaire de remplacer les clés préchargées par de nouvelles.
en.title=Replacing of preloaded keys
en.section_title=New keys
en.chapter=4. Hardware configuration
en.guide=It is recommended to replace the UEFI preloaded keys with new keys used to sign:
en.guide=• the bootloader and the Linux kernel, or
en.guide=• the image of the Linux kernel in EFI format.
en.note.Information=To protect the kernel command line parameters detailed in section 5.2 or to load a rebuilt Linux kernel as detailed in section 5.3, it is necessary to replace the preloaded keys with new ones.
why=Les clés préchargées (Microsoft) font confiance à tout binaire signé par Microsoft : n'importe quel shim ou chargeur vulnérable, signé et ancien, permet de contourner le Secure Boot (ex. BootHole, CVE-2020-10713). Remplacer les clés réduit la confiance à la seule organisation.
check=Secure Boot inactif : NON CONFORME. Sinon, « mokutil --db » est cherché pour une mention « Microsoft » dans la base db : présente → NON CONFORME ; absente → « A VERIFIER » (il reste à confirmer que les clés sont bien celles de l'organisation).
fix=Générer ses clés PK/KEK/db (sbctl create-keys), les enrôler en mode Setup (sbctl enroll-keys), signer chargeur et noyau ou l'UKI, puis mettre en place une IGC pour gérer ces clés.
remark=Certaines cartes (GPU, réseau) embarquent des Option ROM signées par Microsoft : retirer ces clés peut empêcher le démarrage. « sbctl enroll-keys -m » garde les clés Microsoft, ce qui rend R4 non conforme.
en.why=Preloaded (Microsoft) keys trust any binary signed by Microsoft: any old, signed, vulnerable shim or bootloader can be used to bypass Secure Boot (e.g. BootHole, CVE-2020-10713). Replacing the keys restricts trust to your own organisation.
en.check=Secure Boot disabled: NON-COMPLIANT. Otherwise "mokutil --db" is searched for a "Microsoft" entry in the db database: present → NON-COMPLIANT; absent → "TO CHECK" (it remains to be confirmed that the keys belong to the organisation).
en.fix=Generate your own PK/KEK/db keys (sbctl create-keys), enrol them in Setup mode (sbctl enroll-keys), sign the bootloader and kernel or the UKI, then set up a PKI to manage these keys.
en.remark=Some cards (GPU, network) carry Option ROMs signed by Microsoft: removing these keys may prevent booting. "sbctl enroll-keys -m" keeps the Microsoft keys, which makes R4 non-compliant.
@R5
title=Configurer un mot de passe pour le chargeur de démarrage
section=5.1
section_title=Chargeur de démarrage
chapter=5. Configuration du noyau Linux
guide=Un chargeur de démarrage permettant de protéger son démarrage par mot de passe est à privilégier. Ce mot de passe doit empêcher un utilisateur quelconque de modifier ses options de configuration. Quand le chargeur de démarrage n’offre pas la possibilité de lui adjoindre un mot de passe, une autre mesure technique ou organisationnelle doit être mise en place afin de bloquer toutes tentatives de modification des options de configuration par un utilisateur non-autorisé.
note.Information=GNU GRUB 2 (chargeur de démarrage pour architecture x86) offre la possibilité d’ajouter un mot de passe de déverrouillage. Consultez la documentation [16] pour de plus amples informations.
note.Attention=Un changement de configuration du chargeur de démarrage peut nécessiter l’exécution d’un logiciel tiers pour être pris en compte dans la configuration (update-grub par exemple) ainsi que le redémarrage complet du système.
en.title=Configuring a password on the bootloader
en.section_title=Bootloader
en.chapter=5. Linux kernel configuration
en.guide=A bootloader that protects its boot by a password should be preferred. This password must prevent an ordinary user from changing the bootloader configuration options. When the bootloader does not offer the possibility to set a password, some other technical or organizational measures must be set up to block any user to change the settings.
en.note.Information=GNU GRUB 2 (bootloader for x86 architecture) offers the possibility to setup a password. Consult their respective documentation [16] for more information.
en.note.Attention=A change in the configuration of the bootloader may require the execution of a thirdparty utility to be taken into account in the configuration (update-grub for example) as well as a complete reboot of the system.
why=Un chargeur de démarrage modifiable permet d'ajouter des paramètres au noyau (init=/bin/sh, single) et d'obtenir un shell root sans authentification, ou de désactiver les protections du noyau.
check=Le contrôle identifie le chargeur :
check=• GRUB (grub.cfg/user.cfg trouvés) : une directive password_pbkdf2/password doit être présente, ou GRUB2_PASSWORD renseigné dans user.cfg. La ligne modèle « password_pbkdf2 root ${GRUB2_PASSWORD} » que RHEL, Rocky et Alma placent toujours dans grub.cfg ne compte pas si GRUB2_PASSWORD n'est pas défini ;
check=• systemd-boot (variable EFI LoaderInfo, publiée par systemd-boot seul, ou loader.conf présent) : « editor no » est exigé dans loader.conf, car l'édition est autorisée par défaut ;
check=• UKI lancée directement par le firmware (variable StubInfo sans LoaderInfo) : conforme si le Secure Boot est actif, car il n'y a ni menu ni éditeur et la ligne de commande est intégrée et signée ;
check=• sinon « A VERIFIER ».
fix=RHEL/Rocky/Alma : « grub2-setpassword » (écrit GRUB2_PASSWORD dans /boot/grub2/user.cfg). Autres GRUB : grub-mkpasswd-pbkdf2, puis « set superusers » et « password_pbkdf2 » dans /etc/grub.d/40_custom, puis régénérer grub.cfg. systemd-boot : « editor no » dans loader.conf. UKI : garder le Secure Boot actif.
remark=Le menu du firmware reste une porte d'entrée : voir R2. Nécessite root (lecture de /boot).
en.why=An editable bootloader allows adding kernel parameters (init=/bin/sh, single) to get a root shell without authentication, or to disable kernel protections.
en.check=The check identifies the bootloader:
en.check=• GRUB (grub.cfg/user.cfg found): a password_pbkdf2/password directive must be present, or GRUB2_PASSWORD set in user.cfg. The template line "password_pbkdf2 root ${GRUB2_PASSWORD}" that RHEL, Rocky and Alma always put in grub.cfg does not count when GRUB2_PASSWORD is not set;
en.check=• systemd-boot (EFI variable LoaderInfo, published only by systemd-boot, or loader.conf present): "editor no" is required in loader.conf, since editing is allowed by default;
en.check=• UKI started directly by the firmware (StubInfo variable without LoaderInfo): compliant if Secure Boot is enabled, since there is no menu and no editor, and the command line is embedded and signed;
en.check=• otherwise "TO CHECK".
en.fix=RHEL/Rocky/Alma: "grub2-setpassword" (writes GRUB2_PASSWORD to /boot/grub2/user.cfg). Other GRUB: grub-mkpasswd-pbkdf2, then "set superusers" and "password_pbkdf2" in /etc/grub.d/40_custom, then regenerate grub.cfg. systemd-boot: "editor no" in loader.conf. UKI: keep Secure Boot enabled.
en.remark=The firmware menu remains an entry point: see R2. Requires root (reading /boot).
@R6
title=Protéger les paramètres de ligne de commande du noyau et l'initramfs
section=5.2
section_title=Configuration dynamique
chapter=5. Configuration du noyau Linux
guide=Il est recommandé de protéger les paramètres de ligne de commande du noyau Linux et l’initramfs pour qu’ils soient vérifiés lors du démarrage sécurisé UEFI.
en.title=Protecting the kernel command line parameters and the initramfs
en.section_title=Dynamic configuration
en.chapter=5. Linux kernel configuration
en.guide=It is recommended to protect the kernel command line parameters and the initramfs. They should be verified by the UEFI secure boot.
why=Même avec le Secure Boot, un chargeur classique charge un initramfs et une ligne de commande non signés : un attaquant ayant accès à /boot peut les modifier (initramfs piégé, paramètres désactivant des protections).
check=Secure Boot inactif : NON CONFORME. Sinon, présence de la variable EFI StubInfo (publiée par systemd-stub) : démarrage par une Unified Kernel Image, qui embarque et signe noyau, initramfs et ligne de commande → CONFORME. Sinon NON CONFORME.
fix=Générer une UKI (mkinitcpio, dracut --uefi, ukify), la signer avec ses clés Secure Boot (R4) et la démarrer directement ou via systemd-boot.
remark=Le contrôle ne vérifie pas la présence d'une section .cmdline dans l'UKI : sans elle, systemd-stub accepte encore une ligne de commande externe.
en.why=Even with Secure Boot, a classic bootloader loads an unsigned initramfs and command line: an attacker with access to /boot can modify them (trapped initramfs, parameters disabling protections).
en.check=Secure Boot disabled: NON-COMPLIANT. Otherwise, presence of the EFI variable StubInfo (published by systemd-stub): boot from a Unified Kernel Image, which embeds and signs kernel, initramfs and command line → COMPLIANT. Otherwise NON-COMPLIANT.
en.fix=Build a UKI (mkinitcpio, dracut --uefi, ukify), sign it with your Secure Boot keys (R4) and boot it directly or through systemd-boot.
en.remark=The check does not verify that the UKI has a .cmdline section: without it, systemd-stub still accepts an external command line.
@R7
title=Activer l'IOMMU
section=5.2.1
section_title=Configuration de la mémoire
chapter=5. Configuration du noyau Linux
guide=Il est recommandé d’activer l’IOMMU en ajoutant la directive iommu=force à la liste des paramètres du noyau lors du démarrage en plus de celles déjà présentes dans les fichiers de configuration du chargeur de démarrage.
en.title=Activating the IOMMU
en.section_title=Memory configuration
en.chapter=5. Linux kernel configuration
en.guide=It is recommended to enable IOMMU by adding the iommu=force directive to the list kernel parameters during boot in addition to those already present in the bootloader configuration files.
why=Sans IOMMU, un périphérique malveillant ou compromis (Thunderbolt, carte PCIe, FireWire) peut lire et écrire toute la mémoire par DMA, et donc contourner le noyau.
check=Recherche de « iommu=force » dans /proc/cmdline, la ligne de commande avec laquelle le noyau a réellement démarré. Le nombre d'IOMMU actives (/sys/class/iommu) est indiqué pour information.
fix=Ajouter iommu=force aux paramètres du noyau (avec intel_iommu=on sur Intel selon les noyaux), régénérer la configuration du chargeur ou l'UKI, puis redémarrer.
remark=Le contrôle vérifie la directive exigée par le guide, pas l'état effectif : une IOMMU peut être active sans iommu=force.
en.why=Without an IOMMU, a malicious or compromised device (Thunderbolt, PCIe card, FireWire) can read and write all memory through DMA, and so bypass the kernel.
en.check=Looks for "iommu=force" in /proc/cmdline, the command line the kernel actually booted with. The number of active IOMMUs (/sys/class/iommu) is shown for information.
en.fix=Add iommu=force to the kernel parameters (plus intel_iommu=on on Intel, depending on the kernel), regenerate the bootloader configuration or the UKI, then reboot.
en.remark=The check verifies the directive required by the guide, not the effective state: an IOMMU may be active without iommu=force.
@R8
title=Paramétrer les options de configuration de la mémoire
section=5.2.1
section_title=Configuration de la mémoire
chapter=5. Configuration du noyau Linux
guide=Les listes ci-dessous présentent les options de configuration de la mémoire recommandées.
guide=Listes des options de configuration de la mémoire recommandées Les options de configuration de la mémoire détaillées dans cette liste sont à ajouter à la liste des paramètres du noyau lors du démarrage en plus de celles déjà présentes dans le fichier de configuration du chargeur de démarrage :
guide=• l1tf=full,force : active sans possibilité de désactivation ultérieure toutes les contremesures pour la vulnérabilité L1 Terminal Fault (L1TF) présente sur la plupart des processeurs Intel (en 2018 tout du moins). À noter que cela désactive Symmetric MultiThreading (SMT) et peut donc avoir un impact fort sur les performances du système. Cette option n’est toutefois nécessaire que lorsque le système est susceptible d’être utilisé comme hyperviseur. Si les machines virtuelles sont de confiance, c’est-à-dire avec un système d’exploitation invité à la fois de confiance et protégé contre la vulnérabilité L1TF, cette option n’est pas nécessaire et peut même être remplacée par l1tf=off pour maximiser les performances ;
guide=• page_poison=on : active le poisoning des pages de l’allocateur de pages (buddy allocator). Cette fonctionnalité permet de remplir les pages libérées avec des motifs lors de leur libération et de vérifier les motifs lors de leur allocation. Ce remplissage permet de réduire le risque de fuites d’informations à partir des données libérées ;
guide=• pti=on : force l’utilisation de Page Table Isolation (PTI) y compris sur les processeurs se prétendant non impactés par la vulnérabilité Meltdown ;
guide=• slab_nomerge=yes (équivalent à CONFIG_SLAB_MERGE_DEFAULT=n) : désactive la fusion de caches slabs (allocations mémoire dynamiques) de taille identique. Cette fonctionnalité permet de différentier les allocations entre les différents caches slabs, et complique fortement les méthodologies de pétrissage du tas (heap massaging) en cas de heap overflow ;
guide=• slub_debug=FZP : active certaines options de vérification des caches slabs (allocations mémoire dynamiques) :
guide=    ◦ F active les tests de cohérence des métadonnées des caches slabs,
guide=    ◦ Z active le Red Zoning ; dans un cache slab, ajoute une zone rouge après chaque objet afin de détecter des écritures après celui-ci. Il est important de noter que la valeur utilisée pour la zone rouge n’est pas aléatoire et qu’il s’agit donc d’un durcissement bien plus faible que l’utilisation de véritables canaris,
guide=    ◦ P active le poisoning des objets et du padding, c’est-à-dire provoque une erreur lors de l’accès aux zones empoisonnées ;
guide=• spec_store_bypass_disable=seccomp : force le système à utiliser la contre-mesure par défaut (sur un système x86 supportant seccomp) pour la vulnérabilité Spectre v4 (Speculative Store Bypass) ;
guide=• spectre_v2=on : force le système à utiliser une contre-mesure pour la vulnérabilité Spectre v2 (Branch Target Injection). Cette option active spectre_v2_user=on qui évite les attaques Single Threaded Indirect Branch Predictors (STIBP) et Indirect Branch Prediction Barrier 12 (IBPB) ;
guide=• mds=full,nosmt : force le système à utiliser Microarchitectural Data Sampling (MDS) pour atténuer les vulnérabilités des processeurs Intel. L’option mds=full, qui laisse Symmetric MultiThreading (SMT) activé, n’est donc pas une atténuation complète. Cette atténuation nécessite une mise à jour du microcode Intel et atténue également la vulnérabilité TSX Asynchronous Abort (TAA) du processeur Intel sur les systèmes affectés par MDS ;
guide=• mce=0 : force un kernel panic sur les erreurs non corrigées signalées par le support Machine Check. Sinon, certaines d’entre elles provoquent uniquement l’envoi d’un SIGBUS, permettant potentiellement à un processus malveillant de continuer à essayer d’exploiter une vulnérabilité par exemple Rowhammer ;
guide=• page_alloc.shuffle=1 (équivalent à CONFIG_SHUFFLE_PAGE_ALLOCATOR=y) : active le Page allocator randomization qui améliore les performances pour l’utilisation du direct-mapped memory-side-cache mais réduit la prévisibilité des allocations de page et complète ainsi SLAB_FREELIST_RANDOM ;
guide=• rng_core.default_quality=500 : augmente la confiance dans HWRNG du TPM pour une initialisation robuste et rapide du CSPRNG de Linux en créditant la moitié de l’entropie qu’il fournit.
en.title=Configuring the memory options
en.section_title=Memory configuration
en.chapter=5. Linux kernel configuration
en.guide=The lists below show the recommended memory configuration options.
en.guide=Lists of recommended memory configuration options The memory configuration options detailed in this list are to be added to the list of kernel parameters during boot in addition to those already present in the bootloader configuration file:
en.guide=• l1tf=full,force : activate without the possibility of subsequent deactivation all counter measures for the L1 Terminal Fault (L1TF) vulnerability present on most Intel processors (at least in 2018). Note that this disables Symmetric MultiThreading (SMT) and can therefore have a strong impact on system performance. This option is only necessary, however, when the system is likely to be used as a hypervisor. If the virtual machines are trusted, that is, with a guest operating system that is both trusted and protected against the L1TF vulnerability, this option is not necessary and can even be overridden by l1tf=off to maximize performance;
en.guide=• page_poison=on : activate the poisoning of the pages of the page allocator (buddy allocator). This functionality fills the freed pages with a pattern and then checks it on the next reallocation, allowing to reduce the risk of information leaks from the freed data;
en.guide=• pti=on : force the use of Page Table Isolation (PTI) including on processors claiming not to be affected by the Meltdown vulnerability;
en.guide=• slab_nomerge=yes (equivalent to CONFIG_SLAB_MERGE_DEFAULT=n): disables the merging of slab caches (dynamic memory allocations) of identical size. This functionality makes it possible to differentiate the allocations between the different slab caches, and greatly complicates the methodologies of kneading the heap (heap massaging) in the event of heap overflow;
en.guide=• slub_debug=FZP : activate certain options for checking slabs caches (dynamic memory allocation):
en.guide=    ◦ F activates the consistency tests of the metadata of the slab caches;
en.guide=    ◦ Z activates Red Zoning; in a slab cache, add a red zone after each object in order to detect writes after it. It is important to note that the value used for the red zone is not random and therefore this is a much lower hardening than using real canaries;
en.guide=    ◦ P activates the poisoning of objects and padding and causes an error when accessing poisoned areas;
en.guide=• spec_store_bypass_disable=seccomp : force the system to use the default countermeasure (on an x86 system supporting seccomp) for the Spectre v4 (Speculative Store Bypass) vulnerability;
en.guide=• spectre_v2=on : force the system to use a countermeasure for the Spectre v2 (Branch Target Injection) vulnerability. This option activates spectre_v2_user=on which avoids Single Threaded Indirect Branch Predictors (STIBP) and Indirect Branch Prediction Barrier 12 (IBPB) attacks;
en.guide=• mds=full,nosmt : force the system to use Microarchitectural Data Sampling (MDS) to mitigate the vulnerabilities of Intel processors. The mds=full option, which leaves Symmetric MultiThreading (SMT) enabled, is therefore not a full mitigation. This mitigation requires an Intel microcode update and also mitigates the Intel processor TSX Asynchronous Abort (TAA) vulnerability on systems affected by MDS;
en.guide=• mce=0 : force a kernel panic on uncorrected errors reported by Machine Check support. Otherwise, some of them only cause a SIGBUS to be sent, potentially allowing a malicious process to continue trying to exploit a vulnerability such as Rowhammer;
en.guide=• page_alloc.shuffle=1 (equivalent to CONFIG_SHUFFLE_PAGE_ALLOCATOR=y): enables Page allocator randomization which improves performance for using direct-mapped memory-side-cache but reduces predictability of page allocations and completes thus SLAB_FREELIST_RANDOM;
en.guide=• rng_core.default_quality=500 : increase confidence in TPM’s HWRNG for robust and fast Linux CSPRNG initialization by crediting half of the entropy it provides.
why=Ces paramètres de démarrage durcissent l'allocateur mémoire (fuites d'informations, exploitation de débordements du tas) et forcent les contre-mesures contre les failles des processeurs (Meltdown, Spectre, MDS, L1TF).
check=Chaque paramètre est cherché tel quel dans /proc/cmdline : page_poison=on, slab_nomerge (ou slab_nomerge=yes), slub_debug=FZP, page_alloc.shuffle=1, rng_core.default_quality=500.
check=Sur x86, en plus : pti=on, spec_store_bypass_disable=seccomp, spectre_v2=on, mds=full,nosmt, mce=0. Le paramètre l1tf=full,force n'est exigé que si /dev/kvm existe (machine pouvant servir d'hyperviseur).
check=Tous présents : CONFORME ; certains : PARTIEL ; aucun : NON CONFORME.
fix=Ajouter les paramètres à la ligne de commande du noyau (GRUB_CMDLINE_LINUX dans /etc/default/grub, /etc/kernel/cmdline pour une UKI), régénérer, puis redémarrer.
remark=Le guide demande ces paramètres sans tenir compte du processeur, et le contrôle fait de même. pti=on force PTI même sur un CPU non concerné par Meltdown, et les paramètres CPU sont sans effet si /sys/devices/system/cpu/vulnerabilities/* indique « Not affected ».
remark=Points d'attention sur les noyaux récents : mce=0 n'a plus d'effet depuis le noyau 5.18 ; page_poison est remplacé par init_on_free=1 ; slub_debug=FZP a un coût notable en performances ; mds=…,nosmt et l1tf=…,force désactivent l'hyperthreading sur les CPU concernés.
en.why=These boot parameters harden the memory allocator (information leaks, exploitation of heap overflows) and force the countermeasures against CPU flaws (Meltdown, Spectre, MDS, L1TF).
en.check=Each parameter is looked up as is in /proc/cmdline: page_poison=on, slab_nomerge (or slab_nomerge=yes), slub_debug=FZP, page_alloc.shuffle=1, rng_core.default_quality=500.
en.check=On x86, in addition: pti=on, spec_store_bypass_disable=seccomp, spectre_v2=on, mds=full,nosmt, mce=0. The l1tf=full,force parameter is only required if /dev/kvm exists (machine able to act as a hypervisor).
en.check=All present: COMPLIANT; some: PARTIAL; none: NON-COMPLIANT.
en.fix=Add the parameters to the kernel command line (GRUB_CMDLINE_LINUX in /etc/default/grub, /etc/kernel/cmdline for a UKI), regenerate, then reboot.
en.remark=The guide requires these parameters regardless of the CPU, and so does the check. pti=on forces PTI even on a CPU not affected by Meltdown, and the CPU parameters have no effect if /sys/devices/system/cpu/vulnerabilities/* reports "Not affected".
en.remark=Points to watch on recent kernels: mce=0 has had no effect since kernel 5.18; page_poison is superseded by init_on_free=1; slub_debug=FZP has a noticeable performance cost; mds=…,nosmt and l1tf=…,force disable hyperthreading on affected CPUs.
@R9
title=Paramétrer les options de configuration du noyau
section=5.2.2
section_title=Configuration du noyau
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de configuration du noyau recommandées.
guide=Liste des options de configuration du noyau recommandées Les options de configuration du noyau détaillées dans cette liste sont présentées telles que rencontrées dans le fichier de configuration sysctl.conf :
guide=| # Restreint l'accès au buffer dmesg (équivalent à
guide=| # CONFIG_SECURITY_DMESG_RESTRICT = y)
guide=| kernel.dmesg_restrict = 1
guide=| # Cache les adresses noyau dans /proc et les différentes autres interfaces,
guide=| # y compris aux utilisateurs privilégiés
guide=| kernel.kptr_restrict = 2
guide=| # Spécifie explicitement l'espace d'identifiants de processus supporté par le
guide=| # noyau, 65 536 étant une valeur donnée à titre d'exemple
guide=| kernel.pid_max = 65536
guide=| # Restreint l'utilisation du sous-système perf
guide=| kernel.perf_cpu_time_max_percent = 1
guide=| kernel.perf_event_max_sample_rate = 1
guide=| # Interdit l'accès non privilégié à l'appel système perf_event_open (). Avec une
guide=| # valeur plus grande que 2, on impose la possession de CAP_SYS_ADMIN, pour pouvoir
guide=| # recueillir les évènements perf.
guide=| kernel.perf_event_paranoid = 2
guide=| # Active l'ASLR
guide=| kernel.randomize_va_space = 2
guide=| # Désactive les combinaisons de touches magiques (Magic System Request Key)
guide=| kernel.sysrq = 0
guide=| # Restreint l'usage du BPF noyau aux utilisateurs privilégiés
guide=| kernel.unprivileged_bpf_disabled = 1
guide=| # Arrête complètement le système en cas de comportement inattendu du noyau Linux
guide=| kernel.panic_on_oops = 1
en.title=Configuring the kernel options
en.section_title=Kernel configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended kernel configuration options.
en.guide=List of recommended kernel configuration options The detailed kernel configuration options are presented as seen in the sysctl.conf configuration file:
en.guide=| # Restrict access to the dmesg buffer (equivalent to
en.guide=| # CONFIG_SECURITY_DMESG_RESTRICT = y)
en.guide=| kernel.dmesg_restrict = 1
en.guide=| # Hide kernel addresses in /proc and various other interfaces,
en.guide=| # including from privileged users
en.guide=| kernel.kptr_restrict = 2
en.guide=| # Explicitly specify the process id space supported by the kernel,
en.guide=| # 65536 being an example value
en.guide=| kernel.pid_max = 65536
en.guide=| # Restrict the use of the perf subsystem
en.guide=| kernel.perf_cpu_time_max_percent = 1
en.guide=| kernel.perf_event_max_sample_rate = 1
en.guide=| # Prohibit unprivileged access to the perf_event_open () system call.
en.guide=| # With a value greater than 2, we impose the possession of
en.guide=| # CAP_SYS_ADMIN, in order to collect the perf events.
en.guide=| kernel.perf_event_paranoid = 2
en.guide=| # Activate ASLR
en.guide=| kernel.randomize_va_space = 2
en.guide=| # Disable Magic System Request Key combinations
en.guide=| kernel.sysrq = 0
en.guide=| # Restrict kernel BPF usage to privileged users
en.guide=| kernel.unprivileged_bpf_disabled = 1
en.guide=| # Completely shut down the system if the Linux kernel behaves
en.guide=| # unexpectedly
en.guide=| kernel.panic_on_oops = 1
why=Ces paramètres sysctl réduisent les fuites d'informations sur le noyau (adresses, dmesg), limitent les interfaces d'attaque des utilisateurs non privilégiés (perf, BPF, SysRq) et imposent un arrêt en cas de comportement anormal du noyau.
check=Lecture de /proc/sys (valeur en vigueur) pour kernel.dmesg_restrict=1, kptr_restrict=2, perf_cpu_time_max_percent=1, perf_event_max_sample_rate=1, perf_event_paranoid≥2, randomize_va_space=2, sysrq=0, unprivileged_bpf_disabled=1, panic_on_oops=1.
check=Un paramètre absent du noyau n'est pas compté. Le résultat est PARTIEL dès qu'un seul paramètre est conforme.
check=Persistance : chaque valeur conforme doit aussi être celle appliquée au démarrage, calculée comme systemd-sysctl et « sysctl --system » (fichiers *.conf de /etc, /run, /usr/local/lib, /usr/lib et /lib/sysctl.d triés par nom, un nom présent dans /etc masquant le même nom ailleurs, puis /etc/sysctl.conf ; la dernière affectation l'emporte). Valeur bonne en mémoire mais non écrite : « non persisté au démarrage » ; valeur différente au démarrage : signalée avec cette valeur.
fix=Créer /etc/sysctl.d/99-anssi.conf avec ces valeurs, puis « sysctl --system ».
remark=kernel.pid_max = 65536, cité par le guide « à titre d'exemple », n'est pas vérifié. unprivileged_bpf_disabled=2 (valeur par défaut de nombreuses distributions, non modifiable à chaud) est compté non conforme car le guide demande 1. panic_on_oops=1 rend le système indisponible au moindre oops : à évaluer en production.
en.why=These sysctl settings reduce kernel information leaks (addresses, dmesg), limit the attack interfaces available to unprivileged users (perf, BPF, SysRq) and force a halt when the kernel behaves abnormally.
en.check=Reads /proc/sys (the value in force) for kernel.dmesg_restrict=1, kptr_restrict=2, perf_cpu_time_max_percent=1, perf_event_max_sample_rate=1, perf_event_paranoid≥2, randomize_va_space=2, sysrq=0, unprivileged_bpf_disabled=1, panic_on_oops=1.
en.check=A parameter missing from the kernel is not counted. The result is PARTIAL as soon as one parameter is compliant.
en.check=Persistence: each compliant value must also be the one applied at boot, computed like systemd-sysctl and "sysctl --system" (*.conf files from /etc, /run, /usr/local/lib, /usr/lib and /lib/sysctl.d sorted by name, a name in /etc hiding the same name elsewhere, then /etc/sysctl.conf; the last assignment wins). Right in memory but not written: "not persisted for boot"; a different boot value is reported with that value.
en.fix=Create /etc/sysctl.d/99-anssi.conf with these values, then run "sysctl --system".
en.remark=kernel.pid_max = 65536, given by the guide "as an example", is not checked. unprivileged_bpf_disabled=2 (default of many distributions, cannot be changed at runtime) counts as non-compliant because the guide requires 1. panic_on_oops=1 makes the system unavailable at the slightest oops: to be assessed in production.
@R10
title=Désactiver le chargement des modules noyau
section=5.2.2
section_title=Configuration du noyau
chapter=5. Configuration du noyau Linux
guide=Il est recommandé de bloquer le chargement des modules noyau par l’activation de l’option de configuration du noyau kernel.modules_disabled.
guide=Option de configuration de désactivation du chargement des modules noyau L’option de configuration du noyau permettant de bloquer le chargement des modules noyau est présentée telle que rencontrée dans le fichier de configuration /etc/sysctl.conf :
guide=| # Interdit le chargement des modules noyau (sauf ceux déjà chargés à ce point)
guide=| kernel.modules_disabled = 1
guide=Liste des modules noyau chargés par défaut au démarrage Des modules noyau peuvent être définis pour être chargés au démarrage, avant que l’option de configuration du noyau Linux kernel.modules_disabled ne soit active. La liste est définie dans /etc/modules. La liste des modules chargés sur le système à un moment donné peut être trouvée avec la commande lsmod.
note.Attention=Une fois cette option activée, celle-ci n’est plus désactivable sans redémarrer le système. Le chargement d’un nouveau module noyau nécessitera donc également un redémarrage.
en.title=Disabling kernel modules loading
en.section_title=Kernel configuration
en.chapter=5. Linux kernel configuration
en.guide=It is recommended to block the loading of kernel modules by activating the
en.guide=| kernel.modules_disabled configuration option.
en.guide=Configuration option to disable kernel modules loading The kernel configuration option to block the loading of kernel modules is presented as seen in the /etc/sysctl.conf configuration file:
en.guide=| # Prohibits loading of kernel modules (except those already loaded at
en.guide=| # this point)
en.guide=| kernel.modules_disabled = 1
en.guide=List of the kernel modules loaded by default at boot time Kernel modules can be listed to be loaded at boot time, before activating the option kernel.modules_disabled. The list is declared in /etc/modules.
en.guide=The list of currently loaded modules can be found with the command lsmod.
en.note.Attention=Once this option is activated, it cannot be deactivated without rebooting the system. Thus, the loading of a new kernel module will require rebooting as well.
why=Interdire le chargement de modules après le démarrage empêche un attaquant devenu root d'injecter du code dans le noyau (rootkit sous forme de module).
check=Lecture de /proc/sys/kernel/modules_disabled : 1 attendu. La persistance dans sysctl.d n'est pas exigée : ce réglage s'applique en fin de démarrage par une unité dédiée.
fix=Charger au démarrage tous les modules nécessaires, puis appliquer « sysctl -w kernel.modules_disabled=1 » en fin de démarrage (unité systemd dédiée). Ce réglage est irréversible jusqu'au prochain redémarrage.
remark=Incompatible avec le branchement à chaud de matériel nécessitant un nouveau pilote : réservé aux serveurs à configuration figée (niveau R).
en.why=Forbidding module loading after boot prevents an attacker who became root from injecting code into the kernel (rootkit as a module).
en.check=Reads /proc/sys/kernel/modules_disabled: 1 expected. Persistence in sysctl.d is not required: this setting is applied at the end of boot by a dedicated unit.
en.fix=Load every needed module at boot, then apply "sysctl -w kernel.modules_disabled=1" at the end of boot (dedicated systemd unit). This setting cannot be reverted until the next reboot.
en.remark=Incompatible with hot-plugging hardware that needs a new driver: meant for servers with a frozen configuration (level R).
@R11
title=Activer et configurer le LSM Yama
section=5.2.3
section_title=Configuration des processus
chapter=5. Configuration du noyau Linux
guide=Il est recommandé de charger le module de sécurité Yama lors du démarrage, par exemple en passant la directive security=yama au noyau, et d’affecter à l’option de configuration du noyau kernel.yama.ptrace_scope une valeur au moins égale à 1.
en.title=Configuration option of the Yama LSM
en.section_title=Process configuration
en.chapter=5. Linux kernel configuration
en.guide=It is recommended to load the Yama security module at boot time, for example by passing the security=yama directive to the kernel, and to set the kernel configuration option kernel.yama.ptrace_scope a value of at least 1.
why=Yama restreint ptrace : sans lui, tout processus peut s'attacher à un autre processus du même utilisateur et lire ses secrets en mémoire (clés SSH, mots de passe du navigateur).
check=/proc/sys/kernel/yama/ptrace_scope doit exister (Yama chargé) et valoir au moins 1, en mémoire et au démarrage (sysctl.d, voir R9). S'il est absent, Yama n'est pas chargé : NON CONFORME.
fix=Activer Yama (lsm=…,yama ou security=yama sur la ligne de commande selon le noyau) et définir kernel.yama.ptrace_scope = 1 (ou 2/3) dans /etc/sysctl.d.
remark=ptrace_scope=1 autorise encore le débogage d'un processus fils (gdb ./prog) ; 2 réserve ptrace à root ; 3 l'interdit totalement jusqu'au redémarrage.
en.why=Yama restricts ptrace: without it, any process can attach to another process of the same user and read its secrets in memory (SSH keys, browser passwords).
en.check=/proc/sys/kernel/yama/ptrace_scope must exist (Yama loaded) and be at least 1, in memory and at boot (sysctl.d, see R9). If it is missing, Yama is not loaded: NON-COMPLIANT.
en.fix=Enable Yama (lsm=…,yama or security=yama on the command line, depending on the kernel) and set kernel.yama.ptrace_scope = 1 (or 2/3) in /etc/sysctl.d.
en.remark=ptrace_scope=1 still allows debugging a child process (gdb ./prog); 2 restricts ptrace to root; 3 forbids it entirely until reboot.
@R12
title=Paramétrer les options de configuration du réseau IPv4
section=5.2.4
section_title=Configuration du réseau
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de configuration du réseau IPv4 pour un hôte « serveur » typique qui n’effectue pas de routage et ayant une configuration IPv4 minimaliste (adressage statique).
guide=Liste des options de configuration du réseau IPv4 recommandées Les options de configuration du réseau IPv4 détaillées dans cette liste sont recommandées pour un hôte de type « serveur » n’effectuant pas de routage et ayant une configuration IPv4 minimaliste. Elles sont présentées telles que rencontrées dans le fichier de configuration sysctl.conf :
guide=| # Atténuation de l'effet de dispersion du JIT noyau au coût d'un compromis sur
guide=| # les performances associées.
guide=| net.core.bpf_jit_harden = 2
guide=| # Pas de routage entre les interfaces. Cette option est spéciale et peut
guide=| # entrainer des modifications d'autres options. En plaçant cette option au plus
guide=| # tôt, on s'assure que la configuration des options suivantes ne change pas.
guide=| net.ipv4.ip_forward = 0
guide=| # Considère comme invalides les paquets reçus de l'extérieur ayant comme source
guide=| # le réseau 127/8.
guide=| net.ipv4.conf.all.accept_local = 0
guide=| # Refuse la réception de paquet ICMP redirect. Le paramétrage suggéré de cette
guide=| # option est à considérer fortement dans le cas de routeurs qui ne doivent pas
guide=| # dépendre d'un élément extérieur pour déterminer le calcul d'une route. Même
guide=| # pour le cas de machines non-routeurs, ce paramétrage prémunit contre les
guide=| # détournements de trafic avec des paquets de type ICMP redirect.
guide=| net.ipv4.conf.all.accept_redirects = 0
guide=| net.ipv4.conf.default.accept_redirects = 0
guide=| net.ipv4.conf.all.secure_redirects = 0
guide=| net.ipv4.conf.default.secure_redirects = 0
guide=| net.ipv4.conf.all.shared_media = 0
guide=| net.ipv4.conf.default.shared_media = 0
guide=| # Refuse les informations d'en-têtes de source routing fournies par le paquet
guide=| # pour déterminer sa route.
guide=| net.ipv4.conf.all.accept_source_route = 0
guide=| net.ipv4.conf.default.accept_source_route = 0
guide=| # Empêche le noyau Linux de gérer la table ARP globalement. Par défaut, il peut
guide=| # répondre à une requête ARP d'une interface X avec les informations d'une
guide=| # interface Y. Ce comportement est problématique pour les routeurs et les
guide=| # équipements d'un système en haute disponibilité (VRRP...).
guide=| net.ipv4.conf.all.arp_filter = 1
guide=| # Ne répond aux sollicitations ARP que si l'adresse source et destination sont sur
guide=| # le même réseau et sur l'interface sur laquelle le paquet a été reçu. Il est à
guide=| # noter que la configuration de cette option est à étudier selon le cas d'usage.
guide=| net.ipv4.conf.all.arp_ignore = 2
guide=| # Refuse le routage de paquet dont l'adresse source ou destination est celle de la
guide=| # boucle locale. Cela interdit l'émission de paquet ayant comme source 127/8.
guide=| net.ipv4.conf.all.route_localnet = 0
guide=| # Ignore les sollicitations de type gratuitous ARP. Cette configuration est
guide=| # efficace contre les attaques de type ARP poisoning mais ne s'applique qu'en
guide=| # association avec un ou plusieurs proxy ARP maîtrisés. Elle peut également être
guide=| # problématique sur un réseau avec des équipements en haute disponibilité (VRRP...)
guide=| net.ipv4.conf.all.drop_gratuitous_arp = 1
guide=| # Vérifie que l'adresse source des paquets reçus sur une interface donnée aurait
guide=| # bien été contactée via cette même interface. À défaut, le paquet est ignoré.
guide=| # Selon l'usage, la valeur 1 peut permettre d'accroître la vérification à
guide=| # l'ensemble des interfaces, lorsque l'équipement est un routeur dont le calcul de
guide=| # routes est dynamique. Le lecteur intéressé est renvoyé à la RFC3704 pour tout
guide=| # complément concernant cette fonctionnalité.
guide=| net.ipv4.conf.default.rp_filter = 1
guide=| net.ipv4.conf.all.rp_filter = 1
guide=| # Cette option ne doit être mise à 1 que dans le cas d'un routeur, car pour ces
guide=| # équipements l'envoi de ICMP redirect est un comportement normal. Un équipement
guide=| # terminal n'a pas de raison de recevoir un flux dont il n'est pas destinataire et
guide=| # donc d'émettre un paquet ICMP redirect.
guide=| net.ipv4.conf.default.send_redirects = 0
guide=| net.ipv4.conf.all.send_redirects = 0
guide=| # Ignorer les réponses non conformes à la RFC 1122
guide=| net.ipv4.icmp_ignore_bogus_error_responses = 1
guide=| # Augmenter la plage pour les ports éphémères
guide=| net.ipv4.ip_local_port_range = 32768 65535
guide=| # RFC 1337
guide=| net.ipv4.tcp_rfc1337 = 1
guide=| # Utilise les SYN cookies. Cette option permet la prévention d'attaque de
guide=| # type SYN flood.
guide=| net.ipv4.tcp_syncookies = 1
en.title=IPv4 configuration options
en.section_title=Network configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the IPv4 network configuration options for a typical “server” host that does not perform routing and has a minimalistic IPv4 configuration (static addressing).
en.guide=List of recommended IPv4 configuration options The IPv4 network configuration options detailed in this list are recommended for a “server” type host that does not perform routing and has a minimalist IPv4 configuration. They are presented as encountered in the sysctl.conf configuration file:
en.guide=| # Mitigation of the dispersion effect of the kernel JIT at the cost of a
en.guide=| # compromise on the associated performance.
en.guide=| net.core.bpf_jit_harden = 2
en.guide=| # No routing between interfaces. This option is special and may
en.guide=| # cause modifications to other options. By setting this option early
en.guide=| # we make sure that the configuration of the following options does
en.guide=| # not change.
en.guide=| net.ipv4.ip_forward = 0
en.guide=| # Consider as invalid the packets received from outside whose source
en.guide=| # is the 127/8 network.
en.guide=| net.ipv4.conf.all.accept_local = 0
en.guide=| # Deny receipt of ICMP redirect packet. The suggested setting of this
en.guide=| # option is to be strongly considered in the case of routers which must not
en.guide=| # depend on an external element to determine the calculation of a route. Even
en.guide=| # for non-router machines, this setting protects against
en.guide=| # traffic diversions with ICMP redirect packets.
en.guide=| net.ipv4.conf.all.accept_redirects = 0
en.guide=| net.ipv4.conf.default.accept_redirects = 0
en.guide=| net.ipv4.conf.all.secure_redirects = 0
en.guide=| net.ipv4.conf.default.secure_redirects = 0
en.guide=| net.ipv4.conf.all.shared_media = 0
en.guide=| net.ipv4.conf.default.shared_media = 0
en.guide=| # Deny the source routing header information supplied by the
en.guide=| # packet to determine its route.
en.guide=| net.ipv4.conf.all.accept_source_route = 0
en.guide=| net.ipv4.conf.default.accept_source_route = 0
en.guide=| # Prevent the Linux kernel from handling the ARP table globally. By default,
en.guide=| # it can respond to an ARP request from an X interface with information
en.guide=| # from an interface Y. This behavior is problematic for routers and
en.guide=| # equipment of a high availability system (VRRP, etc.).
en.guide=| net.ipv4.conf.all.arp_filter = 1
en.guide=| # Respond to ARP requests only if the source and destination addresses are on
en.guide=| # the same network and come from the same interface on which the packet was
en.guide=received.
en.guide=| # Note that the configuration of this option is to be studied according to the
en.guide=| # use case.
en.guide=| net.ipv4.conf.all.arp_ignore = 2
en.guide=| # Refuse the routing of packets whose source or destination address is that
en.guide=| # of the local loopback. This prohibits the transmission of packets with
en.guide=| # source network 127/8.
en.guide=| net.ipv4.conf.all.route_localnet = 0
en.guide=| # Ignore gratuitous ARP requests. This configuration is
en.guide=| # effective against ARP poisoning attacks but only applicable
en.guide=| # in association with one or more controlled ARP proxies.
en.guide=| # This option can be problematic on networks with devices
en.guide=| # in a high availability setup (VRRP, etc.).
en.guide=| net.ipv4.conf.all.drop_gratuitous_arp = 1
en.guide=| # Check that the source address of packets received on a given interface
en.guide=| # would have been contacted via this same interface. Otherwise, the packet
en.guide=| # is ignored. Depending on usage, the value 1 can increase the verification to
en.guide=| # all the interfaces, when the device is a router for which the calculation of
en.guide=| # routes is dynamic. The interested reader is referred to RFC3704 for all
en.guide=| # details for this feature.
en.guide=| net.ipv4.conf.default.rp_filter = 1
en.guide=| net.ipv4.conf.all.rp_filter = 1
en.guide=| # This option should only be set to 1 in the case of a router because for such
en.guide=| # equipment sending ICMP redirect is normal behaviour. A non-routing
en.guide=| # equipment has no reason to receive a flow for which it is not the recipient
en.guide=| # and therefore to send an ICMP redirect packet.
en.guide=| net.ipv4.conf.default.send_redirects = 0
en.guide=| net.ipv4.conf.all.send_redirects = 0
en.guide=| # Ignore responses that do not comply with RFC 1122
en.guide=| net.ipv4.icmp_ignore_bogus_error_responses = 1
en.guide=| # Increase the range for ephemeral ports
en.guide=| net.ipv4.ip_local_port_range = 32768 65535
en.guide=| # RFC 1337
en.guide=| net.ipv4.tcp_rfc1337 = 1
en.guide=| # Use SYN cookies to prevent SYN flood type attacks.
en.guide=| net.ipv4.tcp_syncookies = 1
why=Ces paramètres réseau IPv4 protègent un hôte non routeur contre l'usurpation d'adresse, le détournement de trafic (ICMP redirect, source routing), certaines attaques ARP et SYN flood.
check=Lecture de /proc/sys/net/… pour les 23 paramètres du guide (ip_forward=0, accept_redirects=0, secure_redirects=0, shared_media=0, accept_source_route=0, arp_filter=1, arp_ignore=2, rp_filter=1, send_redirects=0, tcp_syncookies=1, tcp_rfc1337=1, bpf_jit_harden=2, ip_local_port_range=32768 65535…).
check=Les valeurs « all » et « default » sont vérifiées séparément, en mémoire et au démarrage (sysctl.d, voir R9). PARTIEL dès qu'un paramètre est conforme.
check=Dans un conteneur, net.ipv4.* est propre à son espace réseau et reste vérifié ; net.core.bpf_jit_harden, global, relève de l'hôte et n'est pas compté.
fix=Ajouter les valeurs du guide dans /etc/sysctl.d/99-anssi.conf, puis « sysctl --system ».
remark=Ces valeurs visent un serveur sans routage à adressage statique. Sur un hôte Docker/Kubernetes, un VPN ou un routeur, ip_forward=1 et rp_filter=2 sont nécessaires : l'écart est alors légitime et à documenter.
en.why=These IPv4 network settings protect a non-router host against address spoofing, traffic hijacking (ICMP redirect, source routing), some ARP attacks and SYN floods.
en.check=Reads /proc/sys/net/… for the 23 settings of the guide (ip_forward=0, accept_redirects=0, secure_redirects=0, shared_media=0, accept_source_route=0, arp_filter=1, arp_ignore=2, rp_filter=1, send_redirects=0, tcp_syncookies=1, tcp_rfc1337=1, bpf_jit_harden=2, ip_local_port_range=32768 65535…).
en.check="all" and "default" values are checked separately, in memory and at boot (sysctl.d, see R9). PARTIAL as soon as one setting is compliant.
en.check=In a container, net.ipv4.* belongs to its own network namespace and is still checked; net.core.bpf_jit_harden is global, belongs to the host and is not counted.
en.fix=Add the guide's values to /etc/sysctl.d/99-anssi.conf, then run "sysctl --system".
en.remark=These values target a non-routing server with static addressing. On a Docker/Kubernetes host, a VPN or a router, ip_forward=1 and rp_filter=2 are needed: the deviation is then legitimate and should be documented.
@R13
title=Désactiver le plan IPv6
section=5.2.4
section_title=Configuration du réseau
chapter=5. Configuration du noyau Linux
guide=Quand IPv6 n’est pas utilisé, il est recommandé de désactiver la pile IPv6 en :
guide=• ajoutant la directive ipv6.disable=1 à la liste des paramètres du noyau choisi lors du démarrage en plus de celles déjà présentes dans les fichiers de configuration du chargeur de démarrage,
guide=• activant les options de configuration du réseau présentées dans la liste ci-dessous.
guide=Liste des options de configuration du réseau pour désactiver le plan IPv6 Les options de configuration du réseau détaillées dans cette liste désactivent le plan IPv6. Elles sont présentées telles que rencontrées dans le fichier de configuration
guide=sysctl.conf :
guide=| net.ipv6.conf.default.disable_ipv6 = 1
guide=| net.ipv6.conf.all.disable_ipv6 = 1
note.Information=Avec GNU GRUB 2, la désactivation du plan IPv6 est possible en ajoutant la directive ipv6.disable=1 à l’option suivante dans le fichier de configuration /etc/default/grub :
note.Information=| GRUB_CMDLINE_LINUX = " ipv6.disable = 1"
en.title=Disabling IPv6
en.section_title=Network configuration
en.chapter=5. Linux kernel configuration
en.guide=When IPv6 is not used, it is recommended to disable the IPv6 stack by :
en.guide=• adding the directive ipv6.disable=1 to the list of kernel boot parameters in addition to those already present in the configuration files of the bootloader,
en.guide=• enabling the network configuration options shown in the list below.
en.guide=List of networking configuration options to disable IPv6 The network configuration options detailed in this list and disabling IPv6 are presented as encountered in the sysctl.conf configuration file:
en.guide=| net.ipv6.conf.default.disable_ipv6 = 1
en.guide=| net.ipv6.conf.all.disable_ipv6 = 1
en.note.Information=With GNU GRUB 2, disabling IPv6 plan is possible by adding the following option in the configuration file /etc/default/grub:
en.note.Information=| GRUB_CMDLINE_LINUX = " ipv6.disable = 1"
why=Une pile IPv6 active mais non administrée est une surface d'attaque invisible : autoconfiguration (SLAAC), annonces de routeur malveillantes, filtrage pare-feu souvent oublié.
check=CONFORME si /proc/sys/net/ipv6 est absent ou si « ipv6.disable=1 » est dans /proc/cmdline.
check=Sinon, disable_ipv6=1 (all et default) sans le paramètre de démarrage : PARTIEL. Adresse IPv6 globale configurée : « A VERIFIER » (IPv6 utilisé, à sécuriser comme IPv4). Pile active sans adresse globale : NON CONFORME. Dans un conteneur, la ligne de commande est celle de l'hôte : disable_ipv6=1 dans son espace réseau suffit (CONFORME).
fix=Si IPv6 n'est pas utilisé : ajouter ipv6.disable=1 aux paramètres du noyau, plus net.ipv6.conf.all.disable_ipv6 = 1 et net.ipv6.conf.default.disable_ipv6 = 1.
remark=La recommandation est conditionnelle (« quand IPv6 n'est pas utilisé ») : si IPv6 est en service, l'objectif devient de le durcir et de le filtrer comme IPv4.
en.why=An IPv6 stack that is active but not managed is an invisible attack surface: autoconfiguration (SLAAC), rogue router advertisements, firewall filtering often forgotten.
en.check=COMPLIANT if /proc/sys/net/ipv6 is missing or if "ipv6.disable=1" is in /proc/cmdline.
en.check=Otherwise, disable_ipv6=1 (all and default) without the boot parameter: PARTIAL. Global IPv6 address configured: "TO CHECK" (IPv6 in use, to be secured like IPv4). Active stack without a global address: NON-COMPLIANT. In a container, the command line is the host's: disable_ipv6=1 in its network namespace is enough (COMPLIANT).
en.fix=If IPv6 is not used: add ipv6.disable=1 to the kernel parameters, plus net.ipv6.conf.all.disable_ipv6 = 1 and net.ipv6.conf.default.disable_ipv6 = 1.
en.remark=The recommendation is conditional ("when IPv6 is not used"): if IPv6 is in service, the goal becomes hardening and filtering it like IPv4.
@R14
title=Paramétrer les options de configuration des systèmes de fichiers
section=5.2.5
section_title=Configuration des systèmes de fichiers
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de configuration des systèmes de fichiers recommandées au format du ficher de configuration sysctl.conf.
guide=Liste des options de configuration des systèmes de fichiers recommandées Les options de configuration des systèmes de fichiers détaillées dans cette liste sont présentées telles que rencontrées dans le fichier de configuration sysctl.conf :
guide=| # Désactive la création de coredump pour les exécutables setuid
guide=| # Notez qu'il est possible de désactiver tous les coredumps avec la
guide=| # configuration CONFIG_COREDUMP=n
guide=| fs.suid_dumpable = 0
guide=| # Disponible à partir de la version 4.19 du noyau Linux, permet d'interdire
guide=| # l'ouverture des FIFOS et des fichiers "réguliers" qui ne sont pas la propriété
guide=| # de l'utilisateur dans les dossiers sticky en écriture pour tout le monde.
guide=| fs.protected_fifos = 2
guide=| fs.protected_regular = 2
guide=| # Restreint la création de liens symboliques à des fichiers dont l'utilisateur
guide=| # est propriétaire. Cette option fait partie des mécanismes de prévention contre
guide=| # les vulnérabilités de la famille Time of Check - Time of Use (Time of Check -
guide=| # Time of Use)
guide=| fs.protected_symlinks = 1
guide=| # Restreint la création de liens durs à des fichiers dont l'utilisateur est
guide=| # propriétaire. Ce sysctl fait partie des mécanismes de prévention contre les
guide=| # vulnérabilités Time of Check - Time of Use, mais aussi contre la possibilité de
guide=| # conserver des accès à des fichiers obsolètes
guide=| fs.protected_hardinks = 1
en.title=File system configuration options
en.section_title=File system configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended file system configuration options in the sysctl.conf configuration file format.
en.guide=List of recommended file system configuration options The file system configuration options detailed in this list are presented as encountered in the sysctl.conf configuration file:
en.guide=| # Disable coredump creation for setuid executables
en.guide=| # Note that it is possible to disable all coredumps with the
en.guide=| # configuration CONFIG_COREDUMP=n
en.guide=| fs.suid_dumpable = 0
en.guide=| # Available from version 4.19 of the Linux kernel, allows to prohibit
en.guide=| # opening FIFOs and "regular" files that are not owned by the user
en.guide=| # in sticky folders for everyone to write.
en.guide=| fs.protected_fifos = 2
en.guide=| fs.protected_regular = 2
en.guide=| # Restrict the creation of symbolic links to files that the user
en.guide=| # owns. This option is part of the vulnerability prevention mechanisms
en.guide=| # of the Time of Check - Time of Use (Time of Check -
en.guide=| # Time of Use)
en.guide=| fs.protected_symlinks = 1
en.guide=| # Restrict the creation of hard links to files whose user is
en.guide=| # owner. This sysctl is part of the prevention mechanisms against
en.guide=| # Time of Check - Time of Use vulnerabilities, but also against the
en.guide=| # possibility of retaining access to obsolete files
en.guide=| fs.protected_hardlinks = 1
why=Ces options empêchent des attaques classiques sur les répertoires partagés (/tmp) : liens symboliques ou durs piégés (TOCTOU), FIFO ou fichiers déposés par un autre utilisateur, et fuite de mémoire de programmes setuid par core dump.
check=Lecture de /proc/sys/fs : suid_dumpable=0, protected_fifos=2, protected_regular=2, protected_symlinks=1, protected_hardlinks=1, en mémoire et au démarrage (sysctl.d, voir R9).
fix=Dans /etc/sysctl.d/99-anssi.conf : fs.suid_dumpable = 0, fs.protected_fifos = 2, fs.protected_regular = 2, fs.protected_symlinks = 1, fs.protected_hardlinks = 1.
remark=suid_dumpable=2 est souvent fixé par systemd-coredump : le passer à 0 désactive les core dumps des programmes setuid.
en.why=These options prevent classic attacks on shared directories (/tmp): trapped symbolic or hard links (TOCTOU), FIFOs or files planted by another user, and memory leaks of setuid programs through core dumps.
en.check=Reads /proc/sys/fs: suid_dumpable=0, protected_fifos=2, protected_regular=2, protected_symlinks=1, protected_hardlinks=1, in memory and at boot (sysctl.d, see R9).
en.fix=In /etc/sysctl.d/99-anssi.conf: fs.suid_dumpable = 0, fs.protected_fifos = 2, fs.protected_regular = 2, fs.protected_symlinks = 1, fs.protected_hardlinks = 1.
en.remark=suid_dumpable=2 is often set by systemd-coredump: setting it to 0 disables core dumps of setuid programs.
@R15
title=Paramétrer les options de compilation pour la gestion de la mémoire
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour durcir la gestion de la mémoire.
guide=Liste des options de compilation du noyau recommandées pour durcir la gestion de la mémoire
guide=| # Cette option a remplacé CONFIG_DEBUG_RODATA dans le noyau (>=4.11)
guide=| # qui était une dépendance de CONFIG_DEBUG_KERNEL
guide=| CONFIG_STRICT_KERNEL_RWX = y
guide=| # CONFIG_ARCH_OPTIONAL_KERNEL_RWX et CONFIG_ARCH_HAS_STRICT_KERNEL_RWX sont
guide=| # des dépendances de CONFIG_STRICT_KERNEL_RWX
guide=| CONFIG_ARCH_OPTIONAL_KERNEL_RWX = y
guide=| CONFIG_ARCH_HAS_STRICT_KERNEL_RWX = y
guide=| # Vérifie et rapporte les permissions de mapping mémoire dangereuses, par
guide=| # exemple, lorsque les pages noyau sont en écriture et sont exécutables.
guide=| # Cette option n'est pas disponible sur l'ensemble des architectures
guide=| # matérielles (x86 >=4.4, arm64 >=4.10, etc.).
guide=| CONFIG_DEBUG_WX=y
guide=| # Désactive le système de fichiers utilisé uniquement dans le cadre de
guide=| # débogage. Protéger ce système de fichiers nécessite un travail
guide=| # supplémentaire.
guide=| CONFIG_DEBUG_FS=n
guide=| # A partir de la version 4.18 du noyau, ces options ajoutent
guide=| # -fstack-protector-strong à la compilation afin de renforcer le stack canary,
guide=| # il est nécessaire d'avoir une version de GCC au moins égale à 4.9.
guide=| # Avant la version 4.18 du noyau linux, il faut utiliser les options
guide=| # CONFIG_CC_STACKPROTECTOR et CONFIG_CC_STACKPROTECTOR_STRONG
guide=| CONFIG_STACKPROTECTOR = y
guide=| CONFIG_STACKPROTECTOR_STRONG = y
guide=| # Interdit l'accès direct à la mémoire physique.
guide=| # En cas de besoin et uniquement dans ce cas, il est possible d'activer un
guide=| # accès strict à la mémoire, limitant ainsi son accès, avec les options
guide=| # CONFIG_STRICT_DEVMEM = y et CONFIG_IO_STRICT_DEVMEM = y
guide=| #CONFIG_DEVMEM is not set
guide=| # Détecte la corruption de la pile pendant l'appel à l'ordonnanceur
guide=| CONFIG_SCHED_STACK_END_CHECK = y
guide=| # Impose une vérification des limites du mapping mémoire du processus au
guide=| # moment des copies de données.
guide=| CONFIG_HARDENED_USERCOPY = y
guide=| # Interdit de revenir à une vérification du mapping auprès de l'allocateur si
guide=| # l'option précédente a échoué (<=5.15)
guide=| # CONFIG_HARDENED_USERCOPY_FALLBACK is not set
guide=| # Ajout de pages de garde entre les piles noyau. Cela protège contre les effets
guide=| # de bord des débordements de pile (cette option n'est pas supportée sur toutes
guide=| # les architectures).
guide=| CONFIG_VMAP_STACK = y
guide=| # Vérifications exhaustives sur les compteurs de référence du noyau (<=5.4)
guide=| CONFIG_REFCOUNT_FULL = y
guide=| # Vérifie les actions de recopie mémoire qui pourraient provoquer une corruption
guide=| # de structure dans les fonctions noyau str *() et mem *(). Cette vérification est
guide=| # effectuée à la compilation et à l'exécution.
guide=| CONFIG_FORTIFY_SOURCE = y
guide=| # Désactive l'usage dangereux de l'ACPI, pouvant entrainer une écriture directe
guide=| # en mémoire physique.
guide=| # CONFIG_ACPI_CUSTOM_METHOD is not set
guide=| # Interdit tout accès direct à la mémoire du noyau à partir du userspace (<=5.12)
guide=| #CONFIG_DEVKMEM is not set
guide=| # Interdit la fourniture de la disposition de l'image noyau
guide=| #CONFIG_PROC_KCORE is not set
guide=| # Désactive la rétrocompatibilité VDSO, qui rend impossible l'usage de l'ASLR
guide=| #CONFIG_COMPAT_VDSO is not set
guide=| # Empèche les utilisateurs non privilégiés de récupérer des adresses noyau
guide=| # avec dmesg (8)
guide=| CONFIG_SECURITY_DMESG_RESTRICT = y
guide=| # Active les retpoline qui sont nécessaires pour se protéger de Spectre v2
guide=| # GCC >= 7.3.0 est requis.
guide=| CONFIG_RETPOLINE=y
guide=| # Désactive la table vsyscall. Elle n'est plus requise par la libc et est une
guide=| # source potentielle de ROP gadgets.
guide=| CONFIG_LEGACY_VSYSCALL_NONE = y
guide=| CONFIG_LEGACY_VSYSCALL_EMULATE = n
guide=| CONFIG_LEGACY_VSYSCALL_XONLY = n
guide=| CONFIG_X86_VSYSCALL_EMULATION = n
en.title=Compile options for memory management
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compile options to harden memory management.
en.guide=Recommended kernel compile options to harden the kernel memory management
en.guide=| # This option replaced CONFIG_DEBUG_RODATA in the kernel (> = 4.11)
en.guide=| # which was a dependency of CONFIG_DEBUG_KERNEL
en.guide=| CONFIG_STRICT_KERNEL_RWX = y
en.guide=| # CONFIG_ARCH_OPTIONAL_KERNEL_RWX and
en.guide=| # CONFIG_ARCH_HAS_STRICT_KERNEL_RWX are dependencies of
en.guide=| # CONFIG_STRICT_KERNEL_RWX
en.guide=| CONFIG_ARCH_OPTIONAL_KERNEL_RWX = y
en.guide=| CONFIG_ARCH_HAS_STRICT_KERNEL_RWX = y
en.guide=| # Check and report unsafe memory mapping permissions, for
en.guide=| # example, when kernel pages are writable and executable.
en.guide=| # This option is not available on all architectures
en.guide=| # hardware (x86 > = 4.4, arm64 > = 4.10, etc.).
en.guide=| CONFIG_DEBUG_WX=y
en.guide=| # Disable the file system used only for debugging. Protecting this file
en.guide=| # system takes additional work.
en.guide=| CONFIG_DEBUG_FS=n
en.guide=| # Starting with kernel version 4.18, these options add
en.guide=| # -fstack-protector-strong at compilation time to strengthen
en.guide=| # the canary stack, it is necessary to have a version of GCC at least
en.guide=| # equal to 4.9.
en.guide=| # Before version 4.18 of the linux kernel, you must use the options
en.guide=| # CONFIG_CC_STACKPROTECTOR and
en.guide=| # CONFIG_CC_STACKPROTECTOR_STRONG
en.guide=| CONFIG_STACKPROTECTOR = y
en.guide=| CONFIG_STACKPROTECTOR_STRONG = y
en.guide=| # Prohibits direct access to physical memory.
en.guide=| # If necessary and only in this case, it is possible to activate a
en.guide=| # strict access to memory, thus limiting its access, with options
en.guide=| # CONFIG_STRICT_DEVMEM = y and CONFIG_IO_STRICT_DEVMEM = y
en.guide=| #CONFIG_DEVMEM is not set
en.guide=| # Detects stack corruption during the call to the scheduler
en.guide=| CONFIG_SCHED_STACK_END_CHECK = y
en.guide=| # Impose a check of the limits of the memory mapping of the process
en.guide=| # at the time of data copies.
en.guide=| CONFIG_HARDENED_USERCOPY = y
en.guide=| # Forbid the return to a verification of the mapping with the allocator if
en.guide=| # the previous option failed.
en.guide=| # CONFIG_HARDENED_USERCOPY_FALLBACK is not set
en.guide=| # Added cover pages between kernel stacks. This protects against the effects
en.guide=| # of edge of stack overflows (this option is not supported on all
en.guide=| # architectures).
en.guide=| CONFIG_VMAP_STACK = y
en.guide=| # Impose exhaustive checks on kernel reference counters (<=5.4)
en.guide=| CONFIG_REFCOUNT_FULL = y
en.guide=| # Check the memory copy actions that could cause corruption
en.guide=| # of structure in the kernel functions str *() and mem *(). This verification is
en.guide=| # performed at compile time and at runtime.
en.guide=| CONFIG_FORTIFY_SOURCE = y
en.guide=| # Disable the dangerous use of ACPI, which can lead to direct writing
en.guide=| # in physical memory.
en.guide=| # CONFIG_ACPI_CUSTOM_METHOD is not set
en.guide=| # Prohibit direct access to kernel memory from userspace (<=5.12)
en.guide=| #CONFIG_DEVKMEM is not set
en.guide=| # Prohibits provision of kernel image layout
en.guide=| #CONFIG_PROC_KCORE is not set
en.guide=| # Disable VDSO backward compatibility, which makes it impossible
en.guide=| # to use ASLR
en.guide=| #CONFIG_COMPAT_VDSO is not set
en.guide=| # Prevent unprivileged users from retrieving kernel addresses
en.guide=| # with dmesg (8)
en.guide=| CONFIG_SECURITY_DMESG_RESTRICT = y
en.guide=| # Activate retpolines which are necessary to protect yourself from Spectre v2
en.guide=| # GCC > = 7.3.0 is required.
en.guide=| CONFIG_RETPOLINE=y
en.guide=| # Disable the vsyscall table. It is no longer required by libc and is a
en.guide=| # potential source of ROP gadgets.
en.guide=| CONFIG_LEGACY_VSYSCALL_NONE = y
en.guide=| CONFIG_LEGACY_VSYSCALL_EMULATE = n
en.guide=| CONFIG_LEGACY_VSYSCALL_XONLY = n
en.guide=| CONFIG_X86_VSYSCALL_EMULATION = n
why=Ces options de compilation empêchent le noyau d'avoir des pages à la fois inscriptibles et exécutables, protègent la pile (canaris, pile virtuelle), contrôlent les copies entre noyau et espace utilisateur, et ferment les accès bruts à la mémoire (/dev/mem, /proc/kcore).
check=La configuration de compilation du noyau en cours est lue dans /proc/config.gz, /boot/config-$(uname -r) ou /usr/lib/modules/$(uname -r)/config. Chaque option CONFIG_… est comparée à la valeur attendue.
check=Une option attendue à « n » et absente est conforme ; une autre option absente (supprimée ou renommée dans ce noyau) n'est pas comptée. Les alternatives (ex. STACKPROTECTOR|CC_STACKPROTECTOR) couvrent les anciens et nouveaux noms.
fix=Ces options se fixent à la compilation : utiliser un noyau durci (linux-hardened sur Arch, noyau de la distribution s'il est conforme) ou recompiler le noyau avec ces options.
remark=Plusieurs options du guide (2022) ont disparu des noyaux récents (REFCOUNT_FULL, HARDENED_USERCOPY_FALLBACK, DEVKMEM…) et sont ignorées. Les noyaux généralistes privilégient la compatibilité : une non-conformité est attendue hors noyau durci (niveau E).
en.why=These build options keep the kernel from having pages that are both writable and executable, protect the stack (canaries, virtually mapped stack), check copies between kernel and user space, and close raw memory access (/dev/mem, /proc/kcore).
en.check=The build configuration of the running kernel is read from /proc/config.gz, /boot/config-$(uname -r) or /usr/lib/modules/$(uname -r)/config. Each CONFIG_… option is compared with the expected value.
en.check=An option expected to be "n" and missing is compliant; any other missing option (removed or renamed in this kernel) is not counted. Alternatives (e.g. STACKPROTECTOR|CC_STACKPROTECTOR) cover old and new names.
en.fix=These options are set at build time: use a hardened kernel (linux-hardened on Arch, the distribution kernel if it complies) or rebuild the kernel with these options.
en.remark=Several options of the guide (2022) no longer exist in recent kernels (REFCOUNT_FULL, HARDENED_USERCOPY_FALLBACK, DEVKMEM…) and are ignored. General-purpose kernels favour compatibility: non-compliance is expected without a hardened kernel (level E).
@R16
title=Paramétrer les options de compilation pour les structures de données du noyau
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour protéger les structures de données du noyau.
guide=Liste des options de compilation du noyau recommandées pour protéger les structures de données du noyau
guide=| # Vérifie les structures de gestion des autorisations.
guide=| CONFIG_DEBUG_CREDENTIALS = y
guide=| # Vérifie les structures de notification.
guide=| CONFIG_DEBUG_NOTIFIERS = y
guide=| # Vérifie les listes noyau.
guide=| CONFIG_DEBUG_LIST = y
guide=| # Vérifie les tables de Scatter-Gather du noyau.
guide=| CONFIG_DEBUG_SG=y
guide=| # Génère un appel à BUG() en cas de détection de corruption.
guide=| CONFIG_BUG_ON_DATA_CORRUPTION = y
en.title=Compile options for kernel data structures
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to protect kernel data structures.
en.guide=Recommended kernel compile options to protect kernel data structures
en.guide=| # Check the authorisation data structures
en.guide=| CONFIG_DEBUG_CREDENTIALS = y
en.guide=| # Check the notifications data structures
en.guide=| CONFIG_DEBUG_NOTIFIERS = y
en.guide=| # Check kernel lists
en.guide=| CONFIG_DEBUG_LIST = y
en.guide=| # Check the kernel Scatter-Gather tables.
en.guide=| CONFIG_DEBUG_SG=y
en.guide=| # Generate a call to BUG() if corruption is detected.
en.guide=| CONFIG_BUG_ON_DATA_CORRUPTION = y
why=Ces options ajoutent des vérifications d'intégrité sur les structures de données internes du noyau (listes chaînées, credentials, scatter-gather) : une corruption mémoire est détectée et stoppée au lieu d'être exploitée.
check=Lecture de la configuration de compilation (voir R15) : DEBUG_CREDENTIALS, DEBUG_NOTIFIERS, DEBUG_LIST, DEBUG_SG, BUG_ON_DATA_CORRUPTION doivent valoir y.
fix=Noyau compilé avec ces options (noyau durci ou recompilation).
remark=Coût en performances faible à modéré. DEBUG_CREDENTIALS a été supprimée des noyaux récents (6.6+) et n'est alors pas comptée.
en.why=These options add integrity checks on the kernel's internal data structures (linked lists, credentials, scatter-gather): memory corruption is detected and stopped instead of being exploited.
en.check=Reads the build configuration (see R15): DEBUG_CREDENTIALS, DEBUG_NOTIFIERS, DEBUG_LIST, DEBUG_SG, BUG_ON_DATA_CORRUPTION must be y.
en.fix=Kernel built with these options (hardened kernel or rebuild).
en.remark=Low to moderate performance cost. DEBUG_CREDENTIALS was removed from recent kernels (6.6+) and is then not counted.
@R17
title=Paramétrer les options de compilation pour l'allocateur mémoire
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour durcir l’allocateur mémoire.
guide=Liste des options de compilation du noyau recommandées pour durcir l'allocateur mémoire
guide=| # Positionne les informations de chaînage des blocs libres de l'allocateur de
guide=| # manière aléatoire.
guide=| CONFIG_SLAB_FREELIST_RANDOM = y
guide=| # CONFI_SLAB est une dépendance de CONFIG_SLAB_FREELIST_RANDOM
guide=| CONFIG_SLUB=y
guide=| # Protège les métadonnées de l'allocateur en intégrité.
guide=| CONFIG_SLAB_FREELIST_HARDENED = y
guide=| # A partir de la version 4.13 du noyau, cette option désactive le merge des
guide=| # caches SLAB
guide=| CONFIG_SLAB_MERGE_DEFAULT = n
guide=| # Active la vérification des structures de l'allocateur mémoire et réinitialise
guide=| # à zéro les zones allouées à leur libération (nécessite l'activation de
guide=| # l'option de configuration de la mémoire page_poison=on ajoutée à la liste des
guide=| # paramètres du noyau lors du démarrage). Il est préférable d'utiliser
guide=| # l'option de configuration slub_debug de la mémoire ajoutée à la liste des
guide=| # paramètres du noyau lors du démarrage car elle permet une gestion plus fine
guide=| # du slub debug.
guide=| CONFIG_SLUB_DEBUG = y
guide=| # Nettoie les pages mémoire au moment de leur libération.
guide=| CONFIG_PAGE_POISONING = y
guide=| # Nettoyage en profondeur désactivé. Cette option a un coût important;
guide=| # cependant si l'impact en performance est compatible avec le besoin
guide=| # opérationnel de l'équipement il est recommandé de l'activer (<=5.10)
guide=| CONFIG_PAGE_POISONING_NO_SANITY = y
guide=| # Le nettoyage des pages mémoire est effectué avec une réécriture de zéros en
guide=| # lieu et place des données (<=5.10)
guide=| CONFIG_PAGE_POISONING_ZERO = y
guide=| # Désactive la rétrocompatibilité avec brk() qui rend impossible une
guide=| # implémentation de brk() avec l'ASLR.
guide=| #CONFIG_COMPAT_BRK is not set
en.title=Compile options for the memory allocator
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to harden the memory allocator.
en.guide=Recommended kernel compile options to harden the memory allocator
en.guide=| # Randomly position the free block chaining information of the allocator.
en.guide=| CONFIG_SLAB_FREELIST_RANDOM = y
en.guide=| # CONFIG_SLAB is a dependency of CONFIG_SLAB_FREELIST_RANDOM
en.guide=| CONFIG_SLUB=y
en.guide=| # Protects integrity of the allocator's metadata.
en.guide=| CONFIG_SLAB_FREELIST_HARDENED = y
en.guide=| # Starting with kernel version 4.13, this option disables the merge of
en.guide=| # SLAB caches
en.guide=| CONFIG_SLAB_MERGE_DEFAULT = n
en.guide=| # Activates the checking of the memory allocator structures and resets
en.guide=| # to zero the zones allocated when they are released (requires the
en.guide=| # activation of the page_poison=on memory configuration option
en.guide=| # added to the list of kernel parameters during boot). It is better to use
en.guide=| # the slub_debug memory configuration option added to the list of
en.guide=| # kernel parameters during boot as it allows finer management
en.guide=| # from the debug slub.
en.guide=| CONFIG_SLUB_DEBUG = y
en.guide=| # Clean up memory pages when they are freed.
en.guide=| CONFIG_PAGE_POISONING = y
en.guide=| # Deep cleaning disabled. This option comes at a significant cost;
en.guide=| # however if the performance impact is compatible with the need
en.guide=| # operational of the equipment, it is recommended to activate it. (<=5.10)
en.guide=| CONFIG_PAGE_POISONING_NO_SANITY = y
en.guide=| # The cleaning of the memory pages is carried out with a rewrite
en.guide=| # of zeros in place of the data (<=5.10)
en.guide=| CONFIG_PAGE_POISONING_ZERO = y
en.guide=| # Disable backward compatibility with brk () which makes it impossible to
en.guide=| # implementation of brk () with ASLR.
en.guide=| #CONFIG_COMPAT_BRK is not set
why=Durcir l'allocateur (listes de blocs libres aléatoires et protégées, empoisonnement, pas de fusion de caches) rend l'exploitation des débordements de tas et des « use-after-free » beaucoup plus difficile.
check=Lecture de la configuration de compilation (voir R15) : SLAB_FREELIST_RANDOM, SLUB, SLAB_FREELIST_HARDENED, SLUB_DEBUG, PAGE_POISONING… = y ; SLAB_MERGE_DEFAULT et COMPAT_BRK = n.
fix=Noyau compilé avec ces options. À défaut, une partie de l'effet s'obtient au démarrage : slab_nomerge, page_poison=on ou init_on_free=1 (voir R8).
remark=PAGE_POISONING_NO_SANITY et PAGE_POISONING_ZERO ont disparu des noyaux récents et sont ignorées.
en.why=Hardening the allocator (randomised and protected free lists, poisoning, no cache merging) makes heap overflows and use-after-free bugs much harder to exploit.
en.check=Reads the build configuration (see R15): SLAB_FREELIST_RANDOM, SLUB, SLAB_FREELIST_HARDENED, SLUB_DEBUG, PAGE_POISONING… = y; SLAB_MERGE_DEFAULT and COMPAT_BRK = n.
en.fix=Kernel built with these options. Otherwise part of the effect can be obtained at boot: slab_nomerge, page_poison=on or init_on_free=1 (see R8).
en.remark=PAGE_POISONING_NO_SANITY and PAGE_POISONING_ZERO no longer exist in recent kernels and are ignored.
@R18
title=Paramétrer les options de compilation pour la gestion des modules noyau
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour durcir la gestion des modules noyau.
guide=Liste des options de compilation du noyau recommandées pour durcir la gestion des modules noyau
guide=| # Activation du support des modules
guide=| CONFIG_MODULES=y
guide=| # Cette option a remplacé CONFIG_DEBUG_SET_MODULE_RONX dans le noyau (>=4.11)
guide=| CONFIG_STRICT_MODULE_RWX = y
guide=| # Les modules doivent être signés. Attention, les modules ne doivent pas être
guide=| # strippés après signature.
guide=| CONFIG_MODULE_SIG = y
guide=| # Empèche le chargement des modules non signés ou signés avec une clé qui ne
guide=| # nous appartient pas.
guide=| CONFIG_MODULE_SIG_FORCE = y
guide=| # Activer CONFIG_MODULE_SIG_ALL permet de signer tous les modules
guide=| # automatiquement pendant l'étape "make modules_install", sans cette option
guide=| # les modules doivent être signés manuellement en utilisant le script
guide=| # scripts/sign-file. L'option CONFIG_MODULE_SIG_ALL dépend de CONFIG_MODULE_SIG
guide=| # et CONFIG_MODULE_SIG_FORCE, elles doivent donc être activées.
guide=| CONFIG_MODULE_SIG_ALL = y
guide=| # La signature des modules utilise SHA512 comme fonction de hash
guide=| CONFIG_MODULE_SIG_SHA512 = y
guide=| CONFIG_MODULE_SIG_HASH = " sha512"
guide=| # Indique le chemin vers le fichier contenant à la fois la clé privée et son
guide=| # certificat X.509 au format PEM utilisé pour la signature des modules,
guide=| # relatif à la racine du noyau.
guide=| CONFIG_MODULE_SIG_KEY = " certs/signing_key.pem"
en.title=Compile options for the management of kernel modules
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to harden the management of kernel modules.
en.guide=Recommended kernel compile options to harden the management of kernel modules
en.guide=| # Activation of module support
en.guide=| CONFIG_MODULES=y
en.guide=| # This option replaced CONFIG_DEBUG_SET_MODULE_RONX
en.guide=| # in the kernel (> = 4.11)
en.guide=| CONFIG_STRICT_MODULE_RWX = y
en.guide=| # This option replaced CONFIG_DEBUG_SET_MODULE_RONX
en.guide=| # in the kernel (> = 4.11)
en.guide=| CONFIG_MODULE_SIG = y
en.guide=| # Prevent loading modules that are unsigned or signed with a key that
en.guide=| # does not belong to us.
en.guide=| CONFIG_MODULE_SIG_FORCE = y
en.guide=| # Activate CONFIG_MODULE_SIG_ALL allows signing all modules
en.guide=| # automatically during the "make modules_install" step, without this option
en.guide=| # modules must be signed manually using the script
en.guide=| # scripts/sign-file. The CONFIG_MODULE_SIG_ALL option
en.guide=| # depends on CONFIG_MODULE_SIG and CONFIG_MODULE_SIG_FORCE,
en.guide=| # so they must be enabled.
en.guide=| CONFIG_MODULE_SIG_ALL = y
en.guide=| # Module signing uses SHA512 as hash function
en.guide=| CONFIG_MODULE_SIG_SHA512 = y
en.guide=| CONFIG_MODULE_SIG_HASH = " sha512"
en.guide=| # Specifies the path to the file containing both the private key and its
en.guide=| # X.509 certificate in PEM format used for signing modules,
en.guide=| # relative to the root of the kernel.
en.guide=| CONFIG_MODULE_SIG_KEY = " certs/signing_key.pem"
why=Un module noyau s'exécute avec tous les privilèges. Exiger la signature des modules empêche de charger un module arbitraire (rootkit), même en étant root.
check=Si le noyau est compilé sans support des modules (CONFIG_MODULES absent), le résultat est CONFORME. Sinon, les options suivantes sont vérifiées : STRICT_MODULE_RWX, MODULE_SIG, MODULE_SIG_FORCE, MODULE_SIG_ALL, MODULE_SIG_SHA512 (= y) et MODULE_SIG_HASH = sha512.
fix=Noyau avec MODULE_SIG_FORCE=y, ou au minimum « module.sig_enforce=1 » sur la ligne de commande. Avec Secure Boot et lockdown=integrity, la signature est déjà exigée.
remark=Les noyaux de distribution signent leurs modules mais n'imposent souvent pas la signature (MODULE_SIG_FORCE=n) pour permettre DKMS (NVIDIA, VirtualBox…).
en.why=A kernel module runs with full privileges. Requiring signed modules prevents loading an arbitrary module (rootkit), even as root.
en.check=If the kernel is built without module support (CONFIG_MODULES missing), the result is COMPLIANT. Otherwise the following options are checked: STRICT_MODULE_RWX, MODULE_SIG, MODULE_SIG_FORCE, MODULE_SIG_ALL, MODULE_SIG_SHA512 (= y) and MODULE_SIG_HASH = sha512.
en.fix=Kernel with MODULE_SIG_FORCE=y, or at least "module.sig_enforce=1" on the command line. With Secure Boot and lockdown=integrity, signatures are already required.
en.remark=Distribution kernels sign their modules but often do not enforce signatures (MODULE_SIG_FORCE=n) so that DKMS keeps working (NVIDIA, VirtualBox…).
@R19
title=Paramétrer les options de compilation pour les évènements anormaux
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour réagir aux évènements anormaux.
guide=Liste des options de compilation du noyau recommandées pour réagir aux évènements anormaux
guide=| # Émet un rapport sur les conditions d'appel à la macro noyau BUG()
guide=| # et tue le processus à l'origine de l'appel. Ne pas positionner cette variable
guide=| # peut passer sous silence un certain nombre d'erreurs critiques.
guide=| CONFIG_BUG=y
guide=| # Arrête le système en cas d'erreur critique pour couper court à tout comportement
guide=| # erroné.
guide=| CONFIG_PANIC_ON_OOPS = y
guide=| # Empêche le redémarrage de la machine suite à un panic ce qui coupe court à
guide=| # toute tentative d'attaque par force brute. Ceci a évidemment un impact fort
guide=| # sur des serveurs en production.
guide=| CONFIG_PANIC_TIMEOUT = -1
en.title=Compile options for abnormal situations
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to handle abnormal situations.
en.guide=Recommended kernel compile options to handle abnormal situations
en.guide=| # Report on the conditions of the call to the macro kernel BUG ()
en.guide=| # and kill the process that initiated the call. Not setting this variable
en.guide=| # may hide a number of critical errors.
en.guide=| CONFIG_BUG=y
en.guide=| # Shut down the system in the event of a critical error to cut short any
en.guide=| # erroneous behavior.
en.guide=| CONFIG_PANIC_ON_OOPS = y
en.guide=| # Prevents restarting of the machine after a panic which cuts short
en.guide=| # any attempted brute force attack. This obviously has a strong impact
en.guide=| # on production servers.
en.guide=| CONFIG_PANIC_TIMEOUT = -1
why=Face à un comportement anormal du noyau (oops, BUG), s'arrêter est plus sûr que continuer dans un état peut-être corrompu ou sous le contrôle d'un attaquant.
check=Lecture de la configuration de compilation (voir R15) : BUG=y, PANIC_ON_OOPS=y, PANIC_TIMEOUT=-1.
fix=Noyau compilé avec ces options, ou équivalent dynamique kernel.panic_on_oops = 1 (R9) et kernel.panic = -1.
remark=Arbitrage disponibilité/intégrité : un oops bénin rendra la machine indisponible. PANIC_TIMEOUT=-1 redémarre immédiatement.
en.why=When the kernel behaves abnormally (oops, BUG), stopping is safer than carrying on in a state that may be corrupted or controlled by an attacker.
en.check=Reads the build configuration (see R15): BUG=y, PANIC_ON_OOPS=y, PANIC_TIMEOUT=-1.
en.fix=Kernel built with these options, or the dynamic equivalent kernel.panic_on_oops = 1 (R9) and kernel.panic = -1.
en.remark=Availability/integrity trade-off: a harmless oops will make the machine unavailable. PANIC_TIMEOUT=-1 reboots immediately.
@R20
title=Paramétrer les options de compilation pour les primitives de sécurité du noyau
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente une liste des options de compilation du noyau recommandées pour configurer les primitives de sécurité du noyau.
guide=Liste des options de compilation du noyau recommandées pour configurer les primitives de sécurité du noyau
guide=| # Active la possibilité de filtrer les appels système faits par une
guide=| # application.
guide=| CONFIG_SECCOMP=y
guide=| # Active la possibilité d'utiliser des script BPF (Berkeley Packet Filter).
guide=| CONFIG_SECCOMP_FILTER = y
guide=| # Active les primitives de sécurité du noyau Linux, nécessaire pour les LSM.
guide=| CONFIG_SECURITY=y
guide=| # Active Yama, qui permet de limiter simplement l'usage de l'appel système
guide=| # ptrace (). Une fois les modules de sécurité utilisés par le système
guide=| # sélectionné, il convient de désactiver le support des autres modules de
guide=| # sécurité dans le noyau afin de réduire la surface d'attaque.
guide=| CONFIG_SECURITY_YAMA = y
guide=| # Assure que les structures noyau associées aux LSM sont toujours mappées en
guide=| # lecture seule après le démarrage du système. Dans le cas où SELinux est
guide=| # utilisé, il faut s'assurer que CONFIG_SECURITY_SELINUX_DISABLE is not set,
guide=| # pour que cette option soit disponible. Il n'est alors plus possible de
guide=| # désactiver un LSM une fois le noyau démarré. Il est en revanche encore
guide=| # possible de le faire en modifiant la ligne de commande du noyau. Pour le
guide=| # noyau 4.18 les LSM présents sont: AppArmor, LoadPin, SELinux, Smack, TOMOYO
guide=| # et Yama.
guide=| # CONFIG_SECURITY_WRITABLE_HOOKS is not set
en.title=Compile options for kernel security functions
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to configure kernel security functions.
en.guide=Recommended kernel compile options to configure kernel security functions
en.guide=| # Enables the ability to filter system calls made by an application.
en.guide=| CONFIG_SECCOMP=y
en.guide=| # Activate the possibility of using BPF (Berkeley Packet Filter) scripts.
en.guide=| CONFIG_SECCOMP_FILTER = y
en.guide=| # Enables Linux kernel security primitives, required for LSMs.
en.guide=| CONFIG_SECURITY=y
en.guide=| # Active Yama, which allows to simply limit the use of the system call
en.guide=| # ptrace (). Once the security modules used by the system
en.guide=| # have been selected, support for other security modules should be disabled
en.guide=| # in order to reduce the attack surface.
en.guide=| CONFIG_SECURITY_YAMA = y
en.guide=| # Ensure kernel structures associated with LSMs are always mapped
en.guide=| # read-only after system boot. In the event that SELinux is
en.guide=| # used, make sure that CONFIG_SECURITY_SELINUX_DISABLE is not set,
en.guide=| # for this option to be available. It is then no longer possible to
en.guide=| # disable an LSM after the kernel has booted. It is however still
en.guide=| # possible to do this by modifying the kernel command line. For the
en.guide=| # 4.18 kernel the present LSMs are: AppArmor, LoadPin, SELinux, Smack,
en.guide=| # TOMOYO and Yama.
en.guide=| # CONFIG_SECURITY_WRITABLE_HOOKS is not set
why=Ces options fournissent les mécanismes de sécurité de base : filtrage des appels système (seccomp), cadre LSM, Yama, et empêchent de désactiver SELinux ou de modifier les hooks LSM à chaud.
check=Lecture de la configuration de compilation (voir R15) : SECCOMP, SECCOMP_FILTER, SECURITY, SECURITY_YAMA = y ; SECURITY_SELINUX_DISABLE et SECURITY_WRITABLE_HOOKS = n.
fix=Noyau compilé avec ces options (c'est le cas de la plupart des noyaux de distribution récents).
remark=SECURITY_SELINUX_DISABLE et SECURITY_WRITABLE_HOOKS ont été supprimées (noyau 6.4+) : absentes, elles sont conformes.
en.why=These options provide the basic security mechanisms: system call filtering (seccomp), the LSM framework, Yama, and they prevent disabling SELinux or modifying LSM hooks at runtime.
en.check=Reads the build configuration (see R15): SECCOMP, SECCOMP_FILTER, SECURITY, SECURITY_YAMA = y; SECURITY_SELINUX_DISABLE and SECURITY_WRITABLE_HOOKS = n.
en.fix=Kernel built with these options (true of most recent distribution kernels).
en.remark=SECURITY_SELINUX_DISABLE and SECURITY_WRITABLE_HOOKS were removed (kernel 6.4+): when missing, they are compliant.
@R21
title=Paramétrer les options de compilation pour les plugins du compilateur
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour configurer les plugins du compilateur.
guide=Liste des options de compilation du noyau recommandées pour configurer les plugins du compilateur
guide=| # Active le support des plugins du compilateur (implique l'usage de GCC).
guide=| CONFIG_GCC_PLUGINS = y
guide=| # Amplifie la génération d'entropie au démarrage de l'équipement pour ceux
guide=| # ayant des sources d'entropie inappropriées
guide=| CONFIG_GCC_PLUGIN_LATENT_ENTROPY = y
guide=| # Nettoie le contenu de la pile au moment de l'appel système exit.
guide=| CONFIG_GCC_PLUGIN_STACKLEAK = y
guide=| # Impose l'initialisation des structures en mémoire pour éviter la fuite de
guide=| # données par superposition avec une ancienne structure.
guide=| CONFIG_GCC_PLUGIN_STRUCTLEAK = y
guide=| # Globalisation de l'option précédente au cas du passage de structure par
guide=| # référence entre fonction si celles-ci ont des champs non initialisés.
guide=| CONFIG_GCC_PLUGIN_STRUCTLEAK_BYREF_ALL = y
guide=| # Construit un plan mémoire aléatoire pour les structures système du noyau.
guide=| # Cette option a un impact fort sur les performances. L'option
guide=| # CONFIG_GCC_PLUGIN_RANDSTRUCT_PERFORMANCE = y est à utiliser en substitution si
guide=| # cet impact n'est pas acceptable.
guide=| CONFIG_GCC_PLUGIN_RANDSTRUCT = y
en.title=Compile options for the compiler plugins
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to configure compiler plugins.
en.guide=Recommended kernel compile options to configure compiler plugins
en.guide=| # Enable compiler plugins support (implies the use of GCC).
en.guide=| CONFIG_GCC_PLUGINS = y
en.guide=| # Amplify entropy generation at equipment startup for those
en.guide=| # having inappropriate entropy sources
en.guide=| CONFIG_GCC_PLUGIN_LATENT_ENTROPY = y
en.guide=| # Clean up the contents of the stack at the time of the exit system call.
en.guide=| CONFIG_GCC_PLUGIN_STACKLEAK = y
en.guide=| # Force initialization of structures in memory to avoid data leakage by
en.guide=| # superimposition with an old structure.
en.guide=| CONFIG_GCC_PLUGIN_STRUCTLEAK = y
en.guide=| # Globalization of the previous option in the case of the passage
en.guide=| # of structure by reference between functions if they have uninitialized fields
en.guide=| CONFIG_GCC_PLUGIN_STRUCTLEAK_BYREF_ALL = y
en.guide=| # Build a random memory map for the kernel system structures.
en.guide=| # This option has a strong impact on performance. The option
en.guide=| # CONFIG_GCC_PLUGIN_RANDSTRUCT_PERFORMANCE = y should be used
en.guide=| # instead if this impact is not acceptable.
en.guide=| CONFIG_GCC_PLUGIN_RANDSTRUCT = y
why=Les plugins du compilateur GCC instrumentent le noyau : effacement de la pile noyau en sortie d'appel système (STACKLEAK), initialisation des structures (STRUCTLEAK), disposition aléatoire des structures (RANDSTRUCT), entropie supplémentaire.
check=Lecture de la configuration de compilation (voir R15) : GCC_PLUGINS, GCC_PLUGIN_LATENT_ENTROPY, GCC_PLUGIN_STACKLEAK, GCC_PLUGIN_STRUCTLEAK… et une forme de RANDSTRUCT = y.
fix=Noyau durci compilé avec GCC et ces plugins.
remark=Un noyau compilé avec Clang n'a pas de plugins GCC : les options sont absentes et non comptées (résultat « A VERIFIER » si aucune n'est présente). Les équivalents Clang (INIT_STACK_ALL_ZERO, RANDSTRUCT_FULL) ne sont que partiellement pris en compte.
en.why=GCC compiler plugins instrument the kernel: kernel stack erasing on system call exit (STACKLEAK), structure initialisation (STRUCTLEAK), randomised structure layout (RANDSTRUCT), extra entropy.
en.check=Reads the build configuration (see R15): GCC_PLUGINS, GCC_PLUGIN_LATENT_ENTROPY, GCC_PLUGIN_STACKLEAK, GCC_PLUGIN_STRUCTLEAK… and some form of RANDSTRUCT = y.
en.fix=Hardened kernel built with GCC and these plugins.
en.remark=A kernel built with Clang has no GCC plugins: the options are missing and not counted (result "TO CHECK" if none is present). Clang equivalents (INIT_STACK_ALL_ZERO, RANDSTRUCT_FULL) are only partly taken into account.
@R22
title=Paramétrer les options de compilation pour la pile réseau
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour configurer la pile réseau.
guide=Liste des options de compilation du noyau recommandées pour configurer la pile réseau
guide=| # Désactive le plan IPv6
guide=| #CONFIG_IPV6 option set.
guide=| # Permet de prévenir les attaques de type SYN flood.
guide=| CONFIG_SYN_COOKIES = y
en.title=Compile options of the IP stack
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to configure the IP stack.
en.guide=Recommended kernel compile options to configure the IP stack.
en.guide=| # Disable the IPv6 plan
en.guide=| #CONFIG_IPV6 option is not set.
en.guide=| # Used to prevent SYN flood type attacks.
en.guide=| CONFIG_SYN_COOKIES = y
why=Sans IPv6 compilé, toute la pile IPv6 disparaît de la surface d'attaque ; les SYN cookies protègent contre la saturation par SYN flood.
check=Lecture de la configuration de compilation (voir R15) : IPV6=n et SYN_COOKIES=y.
fix=Noyau sans IPv6 si celui-ci n'est pas utilisé (sinon, écart légitime) ; SYN_COOKIES=y, puis net.ipv4.tcp_syncookies = 1 (R12).
remark=Presque tous les noyaux de distribution intègrent IPv6 : l'écart est attendu et à justifier.
en.why=Without IPv6 built in, the whole IPv6 stack leaves the attack surface; SYN cookies protect against SYN flood exhaustion.
en.check=Reads the build configuration (see R15): IPV6=n and SYN_COOKIES=y.
en.fix=Kernel without IPv6 if it is not used (otherwise a legitimate deviation); SYN_COOKIES=y, then net.ipv4.tcp_syncookies = 1 (R12).
en.remark=Almost every distribution kernel includes IPv6: the deviation is expected and should be justified.
@R23
title=Paramétrer les options de compilation pour divers comportements du noyau
section=5.3.1
section_title=Configuration indépendante de la cible matérielle
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour configurer divers comportements du noyau.
en.title=Compile options for various kernel behaviors
en.section_title=Hardware independent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below provides the recommended kernel compilation options to configure various kernel behaviors.
why=Supprimer des fonctions rarement utiles mais dangereuses : kexec (remplacer le noyau à chaud), hibernation (image mémoire sur disque), binfmt_misc (interpréteurs arbitraires), anciens pseudo-terminaux, chargement de modules.
check=Lecture de la configuration de compilation (voir R15) : KEXEC, HIBERNATION, BINFMT_MISC, LEGACY_PTYS, MODULES = n.
fix=Noyau compilé sans ces fonctions. Équivalents partiels : kernel.kexec_load_disabled = 1, lockdown=integrity, kernel.modules_disabled = 1 (R10).
remark=MODULES=n impose un noyau monolithique : réservé aux systèmes figés.
en.why=Remove features that are rarely useful but dangerous: kexec (replacing the kernel at runtime), hibernation (memory image on disk), binfmt_misc (arbitrary interpreters), legacy pseudo-terminals, module loading.
en.check=Reads the build configuration (see R15): KEXEC, HIBERNATION, BINFMT_MISC, LEGACY_PTYS, MODULES = n.
en.fix=Kernel built without these features. Partial equivalents: kernel.kexec_load_disabled = 1, lockdown=integrity, kernel.modules_disabled = 1 (R10).
en.remark=MODULES=n requires a monolithic kernel: meant for frozen systems.
@R24
title=Paramétrer les options de compilation spécifiques aux architectures 32 bits
section=5.3.2
section_title=Configuration spécifique aux architectures matérielles
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour les architectures de type x86 32 bits. Elles ne sont pas toutes pertinentes sur des architectures 64 bits.
guide=Liste des options de compilation du noyau recommandées pour les architectures 32 bits
guide=| # Active le support des extensions d'adresse physique, ce qui est un prérequis
guide=| # pour le support du bit de permission NX dans la table des pages qui permet de
guide=| # marquer certaines pages comme non exécutables.
guide=| CONFIG_HIGHMEM64G = y
guide=| CONFIG_X86_PAE=y
guide=| # Interdit l'utilisation d'adresses mémoire en dessous d'une certaine valeur
guide=| # (contre-mesure contre les null pointer dereference).
guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 65536
guide=| # Rend non prédictible l'adresse de base du noyau. Cette option complexifie la
guide=| # tâche d'un attaquant.
guide=| CONFIG_RANDOMIZE_BASE = y
en.title=Compile options for 32 bit architectures
en.section_title=Hardware dependent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended kernel compilation options for 32 bit x86 architectures. They are not all relevant on 64 bit architectures.
en.guide=Recommended kernel compile options for 32 bit architectures
en.guide=| # Enable support for physical address extensions, which is a prerequisite
en.guide=| # for support of the NX permission bit in the page table which allows
en.guide=| # certain pages to be marked as non-executable.
en.guide=| CONFIG_HIGHMEM64G = y
en.guide=| CONFIG_X86_PAE=y
en.guide=| # Prohibits the use of memory addresses below a certain value
en.guide=| # (countermeasure against null pointer dereference).
en.guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 65536
en.guide=| # Makes the base address of the kernel unpredictable.
en.guide=| # This option complicates the task of an attacker.
en.guide=| CONFIG_RANDOMIZE_BASE = y
why=Sur x86 32 bits : PAE active le bit NX (pages non exécutables), une adresse minimale de mmap bloque l'exploitation des déréférencements de pointeur nul, et l'adresse de base du noyau est rendue aléatoire (KASLR).
check=Uniquement sur x86 32 bits (N/A ailleurs). Lecture de la configuration de compilation : HIGHMEM64G, X86_PAE, RANDOMIZE_BASE = y ; DEFAULT_MMAP_MIN_ADDR = 65536.
fix=Noyau 32 bits compilé avec PAE et KASLR.
en.why=On 32-bit x86: PAE enables the NX bit (non-executable pages), a minimum mmap address blocks exploitation of null pointer dereferences, and the kernel base address is randomised (KASLR).
en.check=Only on 32-bit x86 (N/A elsewhere). Reads the build configuration: HIGHMEM64G, X86_PAE, RANDOMIZE_BASE = y; DEFAULT_MMAP_MIN_ADDR = 65536.
en.fix=32-bit kernel built with PAE and KASLR.
@R25
title=Paramétrer les options de compilation spécifiques aux architectures x86_64 bits
section=5.3.2
section_title=Configuration spécifique aux architectures matérielles
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour les architectures de type x86_64 bits. Elles ne sont pas toutes pertinentes sur des architectures 32 bits.
guide=Liste des options de compilation du noyau recommandées pour les architectures x86_64 bits
guide=| # Activate le mode complet 64 bits.
guide=| CONFIG_X86_64=y
guide=| # Interdit l'utilisation d'adresses mémoire en dessous d'une certaine valeur
guide=| # (contre-mesure contre les null pointer dereference).
guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 65536
guide=| # Rend non prédictible l'adresse de base du noyau, cette option complexifie
guide=| # la tâche d'un attaquant.
guide=| CONFIG_RANDOMIZE_BASE = y
guide=| # Rend non prédictible l'adresse à laquelle les composants du noyau sont
guide=| # exposés dans l'espace d'adressage des processus.
guide=| CONFIG_RANDOMIZE_MEMORY = y
guide=| # Contre-mesure à l'attaque Meltdown.
guide=| CONFIG_PAGE_TABLE_ISOLATION = y
guide=| # Désactive la rétro-compatibilité 32 bits, ce qui permet de réduire la
guide=| # surface d'attaque mais empêche d'exécuter des binaires 32 bits.
guide=| # CONFIG_IA32_EMULATION is not set
guide=| # Interdit la surcharge par processus de la Local Descriptor Table
guide=| # (mécanisme lié à l'usage de la segmentation).
guide=| # CONFIG_MODIFY_LDT_SYSCALL is not set
en.title=Compile options for x86_64 bit architectures
en.section_title=Hardware dependent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended kernel compilation options for x86_64 architectures. They are not all relevant on 32 bit architectures.
en.guide=Recommended kernel compile options for x86_64 bit architectures
en.guide=| # Activate full 64-bit mode.
en.guide=| CONFIG_X86_64=y
en.guide=| # Prohibits the use of memory addresses below a certain value
en.guide=| # (countermeasure against null pointer dereference).
en.guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 65536
en.guide=| # Makes the base address of the kernel unpredictable, this option complicates
en.guide=| # the task of an attacker.
en.guide=| CONFIG_RANDOMIZE_BASE = y
en.guide=| # Makes the address to which kernel components are exposed in
en.guide=| # the process address space unpredictable.
en.guide=| CONFIG_RANDOMIZE_MEMORY = y
en.guide=| # Countermeasure to the Meltdown attack.
en.guide=| CONFIG_PAGE_TABLE_ISOLATION = y
en.guide=| # Disable 32-bit backwards compatibility, which helps reduce the
en.guide=| # attack surface but prevents 32-bit binaries from being executed.
en.guide=| # CONFIG_IA32_EMULATION is not set
en.guide=| # Prohibits the per-process overloading of the Local Descriptor Table
en.guide=| # (mechanism linked to the use of segmentation).
en.guide=| # CONFIG_MODIFY_LDT_SYSCALL is not set
why=Sur x86_64 : KASLR (adresse de base et disposition mémoire aléatoires), PTI contre Meltdown, adresse minimale de mmap, suppression de l'émulation 32 bits et de modify_ldt (deux surfaces d'attaque historiques).
check=Uniquement sur x86_64 (N/A ailleurs). Lecture de la configuration de compilation : X86_64, RANDOMIZE_BASE, RANDOMIZE_MEMORY, PAGE_TABLE_ISOLATION (ou MITIGATION_PAGE_TABLE_ISOLATION) = y ; DEFAULT_MMAP_MIN_ADDR = 65536 ; IA32_EMULATION et MODIFY_LDT_SYSCALL = n.
fix=Noyau durci. IA32_EMULATION=n empêche d'exécuter des binaires 32 bits (Steam, Wine, anciens logiciels) ; sur les noyaux récents, ia32_emulation=false au démarrage en est un équivalent dynamique.
remark=Les noyaux de distribution gardent généralement l'émulation 32 bits et modify_ldt pour la compatibilité.
en.why=On x86_64: KASLR (randomised base address and memory layout), PTI against Meltdown, minimum mmap address, removal of 32-bit emulation and of modify_ldt (two historical attack surfaces).
en.check=Only on x86_64 (N/A elsewhere). Reads the build configuration: X86_64, RANDOMIZE_BASE, RANDOMIZE_MEMORY, PAGE_TABLE_ISOLATION (or MITIGATION_PAGE_TABLE_ISOLATION) = y; DEFAULT_MMAP_MIN_ADDR = 65536; IA32_EMULATION and MODIFY_LDT_SYSCALL = n.
en.fix=Hardened kernel. IA32_EMULATION=n prevents running 32-bit binaries (Steam, Wine, legacy software); on recent kernels, ia32_emulation=false at boot is a dynamic equivalent.
en.remark=Distribution kernels usually keep 32-bit emulation and modify_ldt for compatibility.
@R26
title=Paramétrer les options de compilation spécifiques aux architectures ARM
section=5.3.2
section_title=Configuration spécifique aux architectures matérielles
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour les architectures de type ARM.
guide=Liste des options de compilation du noyau recommandées pour les architectures ARM
guide=| # Interdit l'utilisation d'adresses mémoire en dessous d'une certaine valeur
guide=| # (contre-mesure contre les null pointer dereference).
guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 32768
guide=| # Maximise la taille de la mémoire virtuelle des processus (et de l'ASLR
guide=| # afférent).
guide=| CONFIG_VMSPLIT_3G = y
guide=| # Interdit les mappings mémoire RWX.
guide=| CONFIG_STRICT_MEMORY_RWX = y
guide=| # Interdit les accès par le noyau à la mémoire utilisateur (mécanisme
guide=| # équivalent sur ARM à SMAP sur x86_64).
guide=| CONFIG_CPU_SW_DOMAIN_PAN = y
guide=| # Cette option de compatibilité avec l'ancienne ABI ARM est dangereuse et
guide=| # ouvre la voie à diverses attaques.
guide=| #CONFIG_OABI_COMPAT is unset
en.title=Compile options for ARM architectures
en.section_title=Hardware dependent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended kernel compilation options for ARM architectures.
en.guide=Recommended kernel compile options for ARM architectures
en.guide=| # Prohibits the use of memory addresses below a certain value
en.guide=| # (countermeasure against null pointer dereference).
en.guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 32768
en.guide=| # Maximizes the size of the virtual memory of the processes (and of the ASLR
en.guide=| # related).
en.guide=| CONFIG_VMSPLIT_3G = y
en.guide=| # Prohibits RWX memory mappings
en.guide=| CONFIG_STRICT_MEMORY_RWX = y
en.guide=| # Prohibits access by the kernel to user memory (mechanism
en.guide=| # equivalent on ARM to SMAP on x86_64).
en.guide=| CONFIG_CPU_SW_DOMAIN_PAN = y
en.guide=| # This option of compatibility with the old ABI ARM is dangerous and
en.guide=| # paves the way for various attacks.
en.guide=| #CONFIG_OABI_COMPAT is not set
why=Sur ARM 32 bits : adresse minimale de mmap, découpage mémoire maximisant l'ASLR, mémoire noyau non RWX, PAN logiciel (le noyau ne peut pas accéder par erreur à la mémoire utilisateur), suppression de l'ancienne ABI.
check=Uniquement sur ARM 32 bits (N/A ailleurs). Lecture de la configuration de compilation : DEFAULT_MMAP_MIN_ADDR = 32768, VMSPLIT_3G, STRICT_KERNEL_RWX, CPU_SW_DOMAIN_PAN = y, OABI_COMPAT = n.
fix=Noyau ARM compilé avec ces options.
en.why=On 32-bit ARM: minimum mmap address, memory split maximising ASLR, non-RWX kernel memory, software PAN (the kernel cannot access user memory by mistake), removal of the old ABI.
en.check=Only on 32-bit ARM (N/A elsewhere). Reads the build configuration: DEFAULT_MMAP_MIN_ADDR = 32768, VMSPLIT_3G, STRICT_KERNEL_RWX, CPU_SW_DOMAIN_PAN = y, OABI_COMPAT = n.
en.fix=ARM kernel built with these options.
@R27
title=Paramétrer les options de compilation spécifiques aux architectures ARM 64 bits
section=5.3.2
section_title=Configuration spécifique aux architectures matérielles
chapter=5. Configuration du noyau Linux
guide=La liste ci-dessous présente les options de compilation du noyau recommandées pour les architectures de type ARM 64 bits.
guide=Liste des options de compilation du noyau recommandées pour les architectures ARM 64 bits
guide=| # Interdit l'utilisation d'adresses mémoire en dessous d'une certaine valeur
guide=| # (contre-mesure contre les null pointer dereference).
guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 32768
guide=| # Rend non prédictible l'adresse de base du noyau, cette option complexifie
guide=| # la tâche d'un attaquant. L'entropie nécessaire à la génération de l'aléa
guide=| # doit être fournie par l'UEFI ou, à défaut, par le chargeur de démarrage.
guide=| CONFIG_RANDOMIZE_BASE = y
guide=| # Interdit les accès par le noyau à la mémoire utilisateur (mécanisme
guide=| # équivalent sur ARM à SMAP sur 86_64).
guide=| CONFIG_ARM64_SW_TTBR0_PAN = y
guide=| # Contre mesure à l'attaque Meltdown.
guide=| CONFIG_UNMAP_KERNEL_AT_EL0 = y
guide=6 Configuration système
en.title=Compile options for ARM 64 bit architectures
en.section_title=Hardware dependent configuration
en.chapter=5. Linux kernel configuration
en.guide=The list below shows the recommended kernel compilation options for ARM 64 bit architectures
en.guide=Recommended kernel compile options for ARM 64 bit architectures
en.guide=| # Prohibits the use of memory addresses below a certain value
en.guide=| # (countermeasure against null pointer dereference).
en.guide=| CONFIG_DEFAULT_MMAP_MIN_ADDR = 32768
en.guide=| # Makes the base address of the kernel unpredictable, this option complicates
en.guide=| # the task of an attacker. The entropy necessary for the generation
en.guide=| # of the hazard must be provided by the UEFI or, failing that, by the
en.guide=| # bootloader.
en.guide=| CONFIG_RANDOMIZE_BASE = y
en.guide=| # Prohibits access by the kernel to user memory (mechanism
en.guide=| # equivalent on ARM to SMAP on 86_64).
en.guide=| CONFIG_ARM64_SW_TTBR0_PAN = y
en.guide=| # Countermeasure to the Meltdown attack.
en.guide=| CONFIG_UNMAP_KERNEL_AT_EL0 = y
en.guide=6 System configuration
why=Sur ARM 64 bits : adresse minimale de mmap, KASLR, PAN logiciel, et retrait du noyau de l'espace d'adressage utilisateur (équivalent de PTI contre Meltdown).
check=Uniquement sur ARM 64 bits (N/A ailleurs). Lecture de la configuration de compilation : DEFAULT_MMAP_MIN_ADDR = 32768, RANDOMIZE_BASE, ARM64_SW_TTBR0_PAN, UNMAP_KERNEL_AT_EL0 = y.
fix=Noyau arm64 compilé avec ces options.
en.why=On 64-bit ARM: minimum mmap address, KASLR, software PAN, and unmapping the kernel from the user address space (the equivalent of PTI against Meltdown).
en.check=Only on 64-bit ARM (N/A elsewhere). Reads the build configuration: DEFAULT_MMAP_MIN_ADDR = 32768, RANDOMIZE_BASE, ARM64_SW_TTBR0_PAN, UNMAP_KERNEL_AT_EL0 = y.
en.fix=arm64 kernel built with these options.
@R28
title=Partitionnement type
section=6.1
section_title=Partitionnement
chapter=6. Configuration système
guide=Le partitionnement type recommandé est le suivant :
guide=| Point de montage  Options                 Description
guide=| ----------------------------------------------------------------------------------------------
guide=| /                 <sans option>           Partition racine, contient le reste de
guide=|                                           l’arborescence
guide=| /boot             nosuid,nodev,noexec     Contient le noyau et le chargeur de démarrage. Pas
guide=|                   (noauto optionnel)      d’accès nécessaire une fois le boot terminé (sauf
guide=|                                           mise à jour)
guide=| /opt              nosuid,nodev            Packages additionnels au système. Montage en lecture
guide=|                   (ro optionnel)          seule si non utilisé
guide=| /tmp              nosuid,nodev,noexec     Fichiers temporaires. Ne doit contenir que des
guide=|                                           éléments non exécutables. Nettoyé après redémarrage
guide=|                                           ou préférablement de type tmpfs
guide=| /srv              nosuid,nodev            Contient des fichiers servis par un service type
guide=|                   (noexec,ro optionnels)  Web, FTP…
guide=| /home             nosuid,nodev,noexec     Contient les HOME utilisateurs.
guide=| /proc             hidepid=2 (1)           Contient des informations sur les processus et le
guide=|                                           système
guide=| /usr              nodev                   Contient la majorité des utilitaires et fichiers
guide=|                                           système
guide=| /var              nosuid,nodev,noexec     Partition contenant des fichiers variables pendant
guide=|                                           la vie du système (mails, fichiers PID, bases de
guide=|                                           données d’un service)
guide=| /var/log (2)      nosuid,nodev,noexec     Contient les logs du système
guide=| /var/tmp          nosuid,nodev,noexec     Fichiers temporaires conservés après extinction
guide=(1) Nécessite de configurer le service systemd-logind du gestionnaire de système et de services systemd (cf. https://wiki.debian.org/Hardening#Mounting_.2Fproc_with_hidepid)
guide=(2) Pour les distributions sous systemd, le service systemd-journald du gestionnaire de système et de services systemd permet d’éviter la saturation des partitions avec notamment les options préfixées par « System » (cf. https://www.freedesktop.org/software/systemd/man/journald.conf.html#SystemMaxUse=)
note.Information=Il faut noter que suivant les systèmes et distributions, certaines options de montage ne seront pas applicables de manière transitoire ; par exemple des logiciels, gestionnaires de paquets ou produits requièrent que les fichiers écrits dans /tmp ou /var doivent être exécutables. Dans ces cas, il est nécessaire d’adapter le partitionnement ou de mettre en place des alternatives ; par exemple pour les distributions dérivées de Debian dont le /var/lib/dpkg nécessite des droits d’exécution, une alternative serait d’implémenter une procédure de maintenance durant laquelle les mises à jour sont installées, à l’image de ce que l’on trouve sur d’autres systèmes d’exploitation.
en.title=Typical partitioning
en.section_title=Partitioning
en.chapter=6. System configuration
en.guide=The recommended typical partitioning is the following:
en.guide=| Mount point   Options               Description
en.guide=| ---------------------------------------------------------------------------------------
en.guide=| /             <without option>      Root partition, contains the rest of the tree
en.guide=| /boot         nosuid,nodev,noexec   Contains the kernel and the bootloader. No access
en.guide=|               (optional noauto)     required once the boot finished (except update)
en.guide=| /opt          nosuid,nodev          Additional packages to the system. Mount read-only
en.guide=|               (optional ro)         if not used
en.guide=| /tmp          nosuid,nodev,noexec   Temporary files. Must contain only non-executable
en.guide=|                                     elements. Cleaned after reboot or preferably type
en.guide=|                                     tmpfs
en.guide=| /srv          nosuid,nodev          Contains files served by a service type Web, FTP…
en.guide=|               (optional noexec,ro)
en.guide=| /home         nosuid,nodev,noexec   Contains the users’ HOME.
en.guide=| /proc         hidepid=2 (1)         Contains information on processes and the system
en.guide=| /usr          nodev                 Contains the majority of utilities and system files
en.guide=| /var          nosuid,nodev,noexec   Partition containing files which content varies
en.guide=|                                     during the life of the system (mails, PID files,
en.guide=|                                     databases of a service)
en.guide=| /var/log (2)  nosuid,nodev,noexec   Contains system logs
en.guide=| /var/tmp      nosuid,nodev,noexec   Temporary files kept after reboot
en.guide=(1) Need to configure the service systemd-logind from systemd and service manager systemd (cf. https://wiki.debian.org/Hardening#Mounting_.2Fproc_with_hidepid)
en.guide=(2) For distributions under systemd, the service systemd-journald from system and service manager systemd makes it possible to avoid the saturation of the system partitions, in particular with the options prefixed by “System” (cf. https://www.freedesktop.org/software/systemd/man/journald.conf.html#SystemMaxUse=)
en.note.Information=It should be noted that depending on the systems and distributions, certain mounting options will not be applicable at specific times; for example some utilities, package managers, or products require that files written to /tmp or /var must be executable. In these cases, it is necessary to adapt the partitioning or to put in place alternative measures; for example for distributions derived from Debian where /var/lib/dpkg requires execute rights, an alternative would be to implement a maintenance procedure during which the updates are installed, like what can be found on other operating systems.
why=Séparer les partitions permet d'appliquer des options de montage restrictives là où elles ont du sens : pas d'exécutable dans /tmp ou /home (noexec), pas de binaire setuid (nosuid), pas de fichier de périphérique (nodev). Cela limite aussi l'impact d'un remplissage disque (/var/log plein).
check=Pour chaque point de montage du guide, les options sont lues dans /proc/mounts (ou dans /etc/fstab si non monté) : /boot nosuid,nodev,noexec ; /opt nosuid,nodev ; /tmp nosuid,nodev,noexec ; /srv nosuid,nodev ; /home nosuid,nodev,noexec ; /proc hidepid=2 (ou hidepid=invisible) ; /usr nodev ; /var nosuid,nodev,noexec ; /var/log nosuid,nodev,noexec ; /var/tmp nosuid,nodev,noexec.
check=Un point non séparé est un écart, sauf /opt et /srv absents ou vides, et /boot dans un conteneur (l'hôte démarre). PARTIEL dès qu'un point est conforme.
fix=Prévoir le partitionnement à l'installation (LVM ou sous-volumes btrfs), puis ajouter les options dans /etc/fstab. /tmp peut être un tmpfs (systemd tmp.mount). Pour /proc : « proc /proc proc defaults,hidepid=2 0 0 » (attention à polkit et logind, qui peuvent nécessiter gid=proc).
remark=noexec sur /home ou /var peut casser des usages légitimes (environnements de développement, scripts d'installation, certaines bases de données) : l'écart est fréquent et doit être justifié au cas par cas.
en.why=Separate partitions make it possible to apply restrictive mount options where they make sense: no executables in /tmp or /home (noexec), no setuid binaries (nosuid), no device files (nodev). They also limit the impact of a full disk (/var/log full).
en.check=For each mount point of the guide, options are read from /proc/mounts (or /etc/fstab if not mounted): /boot nosuid,nodev,noexec; /opt nosuid,nodev; /tmp nosuid,nodev,noexec; /srv nosuid,nodev; /home nosuid,nodev,noexec; /proc hidepid=2 (or hidepid=invisible); /usr nodev; /var nosuid,nodev,noexec; /var/log nosuid,nodev,noexec; /var/tmp nosuid,nodev,noexec.
en.check=A mount point that is not separate is a deviation, except /opt and /srv when missing or empty, and /boot in a container (the host boots). PARTIAL as soon as one mount point is compliant.
en.fix=Plan the partitioning at install time (LVM or btrfs subvolumes), then add the options in /etc/fstab. /tmp can be a tmpfs (systemd tmp.mount). For /proc: "proc /proc proc defaults,hidepid=2 0 0" (beware of polkit and logind, which may need gid=proc).
en.remark=noexec on /home or /var can break legitimate uses (development environments, installation scripts, some databases): the deviation is common and must be justified case by case.
@R29
title=Restreindre les accès au dossier /boot
section=6.1
section_title=Partitionnement
chapter=6. Configuration système
guide=Lorsque c’est possible, il est recommandé de ne pas monter automatiquement la partition /boot. Dans tous les cas, l’accès au dossier /boot doit être uniquement autorisé pour l’utilisateur root.
note.Attention=La modification du montage de /boot demande une adaptation des outils système à cette configuration particulière, notamment pour la mise à jour du noyau et du chargeur de démarrage.
note.Information=L’utilitaire bas niveau, dpkg, qui gère les paquets des distributions dérivées de Debian et qui est utilisé par l’utilitaire apt sur lequel reposent les gestionnaires de paquets, aptitute et synaptic, peut être configuré pour réaliser des commandes particulières avant ou après les commandes d’installation de paquets.
en.title=Access restrictions on /boot
en.section_title=Partitioning
en.chapter=6. System configuration
en.guide=When possible, it is recommended not to automatically mount the /boot partition. In any case, access to the /boot folder should only be allowed for the root user.
en.note.Attention=Changing the /boot mount requires adapting the system tools to this specific configuration, in particular for the update of the kernel and the boot loader.
en.note.Information=The low-level utility, dpkg, which manages packages for Debian-derived distributions and which is used by the apt utility on which the package managers are based, aptitute and synaptic, can be configured to perform specific commands before or after the package installation commands.
why=/boot contient le noyau, l'initramfs et la configuration du chargeur. Les lire aide un attaquant (version exacte du noyau, configuration) et les modifier compromet le prochain démarrage.
check=/boot doit appartenir à root, sans aucun droit pour le groupe ni les autres (masque 077). Si /boot est monté sans l'option noauto dans fstab : PARTIEL (le guide préfère ne pas le monter automatiquement).
fix=« chmod 700 /boot » ; pour une partition vfat, ajouter « fmask=0077,dmask=0077 » dans fstab. Optionnel : « noauto » sur /boot, monté seulement lors des mises à jour.
remark=Avec une partition EFI vfat montée sur /boot, les droits dépendent de fmask/dmask et non de chmod.
en.why=/boot holds the kernel, the initramfs and the bootloader configuration. Reading them helps an attacker (exact kernel version, configuration) and modifying them compromises the next boot.
en.check=/boot must be owned by root, with no rights for group or others (mask 077). If /boot is mounted without the noauto option in fstab: PARTIAL (the guide prefers not mounting it automatically).
en.fix="chmod 700 /boot"; for a vfat partition, add "fmask=0077,dmask=0077" in fstab. Optional: "noauto" on /boot, mounted only during updates.
en.remark=With a vfat EFI partition mounted on /boot, rights depend on fmask/dmask, not on chmod.
@R30
title=Désactiver les comptes utilisateur inutilisés
section=6.2.1
section_title=Comptes utilisateur
chapter=6. Configuration système
guide=Les comptes utilisateur inutilisés doivent être désactivés au niveau du système.
en.title=Removing the unused user accounts
en.section_title=User accounts
en.chapter=6. System configuration
en.guide=Unused user accounts must be deleted from the system.
why=Un compte inutilisé mais actif (ancien employé, compte de test) est une porte d'entrée que personne ne surveille.
check=Les comptes « utilisateur » sont ceux dont l'UID est compris entre UID_MIN et UID_MAX de /etc/login.defs. Sont listés ceux qui peuvent se connecter : shell interactif (ni nologin ni false), compte non expiré, et soit un mot de passe utilisable dans /etc/shadow (ne commençant ni par ! ni par *), soit des clés SSH. Un mot de passe verrouillé n'empêche pas la connexion par clé : ces comptes sont signalés « (cle SSH) ». Les fichiers de clés suivent AuthorizedKeysFile de sshd (défaut .ssh/authorized_keys et .ssh/authorized_keys2, relatifs au répertoire personnel de /etc/passwd). Des comptes actifs : « A VERIFIER », car seul un humain sait si un compte est encore utile. Aucun compte actif : CONFORME, sauf si NSS utilise un annuaire (ldap, sss, winbind, nis, compat), dont les comptes ne figurent pas dans /etc/passwd : « A VERIFIER ».
fix=Verrouiller et faire expirer (« usermod -L -e 1 compte » : l'expiration bloque aussi la connexion par clé SSH), ou supprimer (« userdel -r compte ») les comptes sans usage. Mettre en place une revue périodique des comptes.
en.why=An unused but active account (former employee, test account) is an entry point nobody watches.
en.check="User" accounts are those whose UID lies between UID_MIN and UID_MAX in /etc/login.defs. Listed are those that can log in: interactive shell (neither nologin nor false), account not expired, and either a usable password in /etc/shadow (starting with neither ! nor *) or SSH keys. A locked password does not prevent key login: such accounts are flagged "(SSH key)". Key files follow sshd's AuthorizedKeysFile (default .ssh/authorized_keys and .ssh/authorized_keys2, relative to the home directory in /etc/passwd). Active accounts: "TO CHECK", since only a human knows whether an account is still needed. No active account: COMPLIANT, unless NSS uses a directory (ldap, sss, winbind, nis, compat), whose accounts are not in /etc/passwd: "TO CHECK".
en.fix=Lock and expire ("usermod -L -e 1 account": expiry also blocks SSH key login) or delete ("userdel -r account") unused accounts. Set up a periodic account review.
@R31
title=Utiliser des mots de passe robustes
section=6.2.1
section_title=Comptes utilisateur
chapter=6. Configuration système
guide=Il est conseillé d’appliquer les recommandations de la note technique « Recommandations relatives à l’authentification multifacteur et aux mots de passe » [9]. Ce mot de passe doit être unique et propre à chaque machine.
en.title=User password strength
en.section_title=User accounts
en.chapter=6. System configuration
en.guide=It is recommended to apply the recommendations of the technical note Recommandations relatives à l’authentification multifacteur et aux mots de passe [9]. This password must be unique and specific to each machine.
why=Un mot de passe faible est deviné ou cassé rapidement. Le système doit refuser les mots de passe trop courts ou trop simples dès leur création.
check=Recherche dans la configuration PAM (/etc/pam.d/*, sans commentaires) d'une ligne « password » utilisant pam_pwquality, pam_cracklib ou pam_passwdqc. Absente : NON CONFORME.
check=pam_passwdqc : CONFORME. pam_pwquality/cracklib : la longueur minimale minlen est lue sur la ligne PAM ou dans /etc/security/pwquality.conf (8 par défaut) ; minlen ≥ 12 : CONFORME, sinon PARTIEL.
fix=Installer libpwquality, puis ajouter « password required pam_pwquality.so retry=3 » avant pam_unix (avec use_authtok sur la ligne pam_unix). Dans /etc/security/pwquality.conf : minlen = 12, minclass = 3, maxrepeat = 1, et enforce_for_root.
remark=Le seuil de 12 caractères est une interprétation de la note ANSSI sur les mots de passe, qui dépend du contexte (sensibilité, multifacteur). Seuls les nouveaux mots de passe sont contrôlés.
en.why=A weak password is guessed or cracked quickly. The system must refuse passwords that are too short or too simple as soon as they are set.
en.check=Looks in the PAM configuration (/etc/pam.d/*, comments excluded) for a "password" line using pam_pwquality, pam_cracklib or pam_passwdqc. Missing: NON-COMPLIANT.
en.check=pam_passwdqc: COMPLIANT. pam_pwquality/cracklib: the minimum length minlen is read from the PAM line or from /etc/security/pwquality.conf (8 by default); minlen ≥ 12: COMPLIANT, otherwise PARTIAL.
en.fix=Install libpwquality, then add "password required pam_pwquality.so retry=3" before pam_unix (with use_authtok on the pam_unix line). In /etc/security/pwquality.conf: minlen = 12, minclass = 3, maxrepeat = 1, and enforce_for_root.
en.remark=The 12-character threshold is an interpretation of the ANSSI note on passwords, which depends on context (sensitivity, multi-factor). Only new passwords are checked.
@R32
title=Éxpirer les sessions utilisateur locales
section=6.2.1
section_title=Comptes utilisateur
chapter=6. Configuration système
guide=Les sessions utilisateur locales (console TTY, session graphique) doivent être verrouillées au bout d’un certain délai d’inactivité.
en.title=Configuring a timeout on local user sessions
en.section_title=User accounts
en.chapter=6. System configuration
en.guide=Local user sessions (console TTY, graphical session) must be locked after a certain period of inactivity.
why=Une session ouverte et laissée sans surveillance (console, SSH, session graphique) peut être utilisée par n'importe qui avec les droits de son propriétaire.
check=Recherche d'un TMOUT non nul dans /etc/profile, /etc/profile.d/*.sh, bashrc et zprofile, ou d'un StopIdleSessionSec fini dans systemd-logind (logind.conf et logind.conf.d). L'un des deux suffit.
fix=Créer /etc/profile.d/tmout.sh contenant « TMOUT=600; readonly TMOUT; export TMOUT », et/ou mettre StopIdleSessionSec=900 dans /etc/systemd/logind.conf.d/. Pour une session graphique, activer le verrouillage automatique de l'écran.
remark=Le verrouillage d'écran des environnements graphiques (GNOME, KDE) n'est pas vérifié.
en.why=A session left open and unattended (console, SSH, graphical session) can be used by anyone with its owner's rights.
en.check=Looks for a non-zero TMOUT in /etc/profile, /etc/profile.d/*.sh, bashrc and zprofile, or a finite StopIdleSessionSec in systemd-logind (logind.conf and logind.conf.d). Either is enough.
en.fix=Create /etc/profile.d/tmout.sh containing "TMOUT=600; readonly TMOUT; export TMOUT", and/or set StopIdleSessionSec=900 in /etc/systemd/logind.conf.d/. For a graphical session, enable automatic screen locking.
en.remark=Screen locking in graphical environments (GNOME, KDE) is not checked.
@R33
title=Assurer l'imputabilité des actions d'administration
section=6.2.2
section_title=Comptes administrateur
chapter=6. Configuration système
guide=Les actions d’administration nécessitant des privilèges doivent être tracées afin de pouvoir identifier l’administrateur à l’origine d’une activité malveillante.
en.title=Ensuring the imputability of administration actions
en.section_title=Administrator accounts
en.chapter=6. System configuration
en.guide=The administrative actions that need privileges must be logged in order to identify an administrator account that has a malicious activity. This can be done in multiple ways. One, the most common, is to use dedicated accounts for each administrator and use sudo to execute any privileged command. A second one, more powerful, is to identify the user uniquely on the system, then log all new processes with auditd. Multiple ways can be used at the same time to get a better traceability.
en.guide=Use of dedicated administration accounts and sudo Each administrator must have one or more nominative administration accounts, dedicated (local or remote), and not use the system administration account (or root) as an access account for administration. Authentication secrets must be different depending on the account used. The system administration (or root) account must be disabled. Actions requiring privileged rights must therefore be based on tools, for example sudo, allowing to monitor the activities carried out. The deactivation of an account can involve the invalidation of this account at the level of its password (deletion of the pw_passwd field in the shadow and login shell
en.guide=at /bin/false). However, these actions do not stop an administrator from executing sudo bash to pop a root shell. These are to be combined with organisational measures to forbid using the root account.
en.guide=| # Locking an account
en.guide=usermod -L -e 1 <account >
en.guide=| # Deactivate login shell
en.guide=usermod -s /bin/false <account >
en.guide=Logging the creation of all processes Logging the creation of all processes allows to recreate the succession of operations executed on the system. Then, it is possible to attribute the action to an administrator if this one has previously been identified uniquely. This identification can be done, in other means, by the usage of dedicated accounts or means of authentication (SSH key used for connection…). Thus, this information needs to be logged with the identification data and the PID of the initial process. It is possible to log the creation of all processes on the system with the following auditd rules:
en.guide=| -a exit,always -F arch=b64 -S execve,execveat
en.guide=| -a exit,always -F arch=b32 -S execve,execveat
en.guide=It is important to anticipate that the log volume generated by this method can be huge depending on the tasks the system is doing. It is recommended to use this method combined with a regular log export as recommended in the guide Recommandations de sécurité pour l’architecture d’un système de journalisation [7].
why=Pour enquêter sur un incident, il faut savoir quel administrateur a fait quoi. Un compte root partagé, ou des actions privilégiées non tracées, rendent cela impossible.
check=CONFORME si le compte root est verrouillé (mot de passe commençant par ! ou *, ou shell nologin) et que sudo est installé : chaque administrateur agit sous son propre nom.
check=CONFORME aussi si auditd journalise les créations de processus (règle execve dans auditctl -l ou dans les fichiers de règles). Sinon NON CONFORME.
fix=« passwd -l root », puis administration via sudo nominatif. Et/ou des règles auditd : « -a exit,always -F arch=b64 -S execve,execveat » (et b32).
remark=Le verrouillage de root n'empêche pas « sudo -i » : la traçabilité repose alors sur les journaux de sudo (/var/log/auth.log ou journald).
en.why=Investigating an incident requires knowing which administrator did what. A shared root account, or untracked privileged actions, make that impossible.
en.check=COMPLIANT if the root account is locked (password starting with ! or *, or nologin shell) and sudo is installed: each administrator acts under their own name.
en.check=Also COMPLIANT if auditd logs process creation (execve rule in auditctl -l or in the rule files). Otherwise NON-COMPLIANT.
en.fix="passwd -l root", then administration through personal sudo accounts. And/or auditd rules: "-a exit,always -F arch=b64 -S execve,execveat" (and b32).
en.remark=Locking root does not prevent "sudo -i": traceability then relies on sudo logs (/var/log/auth.log or journald).
@R34
title=Désactiver les comptes de service
section=6.2.3
section_title=Comptes de service
chapter=6. Configuration système
guide=Les comptes de service doivent être désactivés.
en.title=Disabling the service accounts
en.section_title=Service accounts
en.chapter=6. System configuration
en.guide=Service accounts must be disabled.
why=Un compte de service (www-data, postgres…) n'a pas vocation à ouvrir une session. S'il a un shell de connexion valide ou un mot de passe, il devient une porte d'entrée : connexion SSH (par exemple avec une clé déposée dans son répertoire personnel après une compromission), su, console. C'est un moyen de transformer une faille ponctuelle en accès interactif et durable.
check=Chaque compte de /etc/passwd hors root et hors comptes utilisateur (UID hors de UID_MIN–UID_MAX) doit avoir un shell non interactif (nologin, false…) et un mot de passe verrouillé ou absent dans /etc/shadow (! ou *).
check=Les écarts sont listés avec leur cause (shell, mot de passe actif, sans mot de passe). PARTIEL si certains comptes sont conformes.
fix=« usermod -s /usr/sbin/nologin compte » et « passwd -l compte ». Si le service a besoin d'un shell (ex. postgres pour l'administration), passer par « sudo -u postgres psql ».
remark=Certains comptes ont légitimement un shell restreint (git-shell pour git) : écart à justifier.
remark=Ce réglage n'empêche pas l'exécution de commandes par le service lui-même : system(), exec() ou popen() en PHP lancent /bin/sh -c directement, sans passer par le shell déclaré dans /etc/passwd. Contre une exécution de code à distance (RCE), il faut d'autres protections : disable_functions dans PHP, profil AppArmor ou SELinux du service, cloisonnement systemd (R65), noexec sur les répertoires inscriptibles.
en.why=A service account (www-data, postgres…) is not meant to open a session. If it has a valid login shell or a password, it becomes an entry point: SSH login (for instance with a key planted in its home directory after a compromise), su, console. It is a way to turn a one-off flaw into durable interactive access.
en.check=Every account in /etc/passwd other than root and user accounts (UID outside UID_MIN–UID_MAX) must have a non-interactive shell (nologin, false…) and a locked or empty password in /etc/shadow (! or *).
en.check=Deviations are listed with their cause (shell, active password, no password). PARTIAL if some accounts are compliant.
en.fix="usermod -s /usr/sbin/nologin account" and "passwd -l account". If the service needs a shell (e.g. postgres for administration), use "sudo -u postgres psql".
en.remark=Some accounts legitimately have a restricted shell (git-shell for git): deviation to be justified.
en.remark=This setting does not prevent the service itself from running commands: system(), exec() or popen() in PHP start /bin/sh -c directly, without going through the shell declared in /etc/passwd. Against remote code execution (RCE), other protections are needed: disable_functions in PHP, an AppArmor or SELinux profile for the service, systemd sandboxing (R65), noexec on writable directories.
@R35
title=Utiliser des comptes de service uniques et exclusifs
section=6.2.3
section_title=Comptes de service
chapter=6. Configuration système
guide=Chaque service métier (nginx, php, mysql, …) ajouté par l’administrateur doit posséder son propre compte système dédié.
en.title=Uniqueness and exclusivity of service accounts
en.section_title=Service accounts
en.chapter=6. System configuration
en.guide=Each business service (nginx, php, mysql, …) must have its own service account which must be dedicated exclusively to it.
why=Si plusieurs services partagent un même compte (nobody), la compromission de l'un donne accès aux fichiers et aux processus des autres.
check=Recherche de processus exécutés sous nobody, nogroup ou nfsnobody (ps -eo user,comm) : présents → NON CONFORME. Sinon « A VERIFIER » : l'unicité du compte de chaque service métier ne se déduit pas automatiquement.
fix=Créer un compte système dédié par service (useradd -r -s /usr/sbin/nologin svc), ou utiliser DynamicUser=yes dans l'unité systemd.
en.why=If several services share one account (nobody), compromising one gives access to the files and processes of the others.
en.check=Looks for processes running as nobody, nogroup or nfsnobody (ps -eo user,comm): present → NON-COMPLIANT. Otherwise "TO CHECK": whether each business service has its own account cannot be inferred automatically.
en.fix=Create a dedicated system account per service (useradd -r -s /usr/sbin/nologin svc), or use DynamicUser=yes in the systemd unit.
@R36
title=Modifier la valeur par défaut de UMASK
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=La valeur par défaut de UMASK des shells doit être positionnée à 0077 pour permettre un accès au fichier ou au répertoire créé en lecture et écriture uniquement à l’utilisateur propriétaire. Celle-ci peut être spécifiée dans le fichier de configuration /etc/profile que la plupart des shells (bash, dash, ksh…) utiliseront.
guide=La valeur par défaut de UMASK des services doit être étudiée au cas par cas mais devrait généralement être à 0027 (ou plus restrictif). Ceci permet un accès au fichier ou au répertoire créé en lecture uniquement à l’utilisateur propriétaire et à son groupe et un accès en écriture au propriétaire. Pour les services systemd, cette valeur peut être spécifiée dans le fichier de configuration du service avec la directive UMask=0027.
en.title=Changing the default value of UMASK
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=The default value of UMASK for the shells must be set to 0077 in order to allow read and write access to its owner only. This value can be defined in the configuration
en.guide=file /etc/profile that most shells (bash, dash, ksh…) will use.
en.guide=The default value of UMASK for services must be determined for each service, but in most cases, it should be set to 0027 (or more restrictive). This allows read access to its owner and its group, and a full access to its owner. For services such as systemd, this value can be defined directly in the configuration file of the service with the directive UMask=0027.
why=Avec l'umask par défaut (022), tout fichier créé est lisible par tous les utilisateurs. 077 limite l'accès au seul propriétaire, sauf partage explicite.
check=Lecture des umask définis dans /etc/profile, /etc/profile.d/*.sh, bashrc, de UMASK dans /etc/login.defs et de l'argument umask= de pam_umask dans /etc/pam.d (sans argument, pam_umask applique UMASK de login.defs). Toutes les valeurs doivent être 077. Aucune valeur trouvée : NON CONFORME (défaut 022).
fix=« umask 0077 » dans /etc/profile (ou /etc/profile.d/umask.sh) et « UMASK 077 » dans /etc/login.defs. Pour les services : UMask=0027 dans les unités systemd.
remark=L'umask des services (UMask=0027) n'est pas vérifié. Un umask 077 peut gêner le travail collaboratif dans des répertoires partagés.
en.why=With the default umask (022), every file created is readable by all users. 077 restricts access to the owner alone, unless explicitly shared.
en.check=Reads the umask values set in /etc/profile, /etc/profile.d/*.sh, bashrc, UMASK in /etc/login.defs and the umask= argument of pam_umask in /etc/pam.d (without an argument, pam_umask applies UMASK from login.defs). Every value must be 077. No value found: NON-COMPLIANT (default 022).
en.fix="umask 0077" in /etc/profile (or /etc/profile.d/umask.sh) and "UMASK 077" in /etc/login.defs. For services: UMask=0027 in systemd units.
en.remark=The services' umask (UMask=0027) is not checked. A 077 umask can hinder collaborative work in shared directories.
@R37
title=Utiliser des fonctionnalités de contrôle d'accès obligatoire MAC
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Il est recommandé d’utiliser les fonctionnalités de Mandatory Access Control ou contrôle d’accès obligatoire (MAC) en plus du traditionnel modèle utilisateur Unix, Discretionary Access Control ou contrôle d’accès discrétionnaire (DAC), voire éventuellement de les combiner avec des mécanismes de cloisonnement.
en.title=Using Mandatory Access Control features
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=It is recommended to use the Mandatory Access Control (MAC) feature in addition to the traditional Unix user model, Discretionary Access Control (DAC), or possibly combine them with partitioning mechanisms.
why=Le contrôle d'accès discrétionnaire Unix laisse chaque propriétaire libre de ses fichiers et donne tout pouvoir à root. Un MAC (SELinux, AppArmor) confine les programmes selon une politique : un service compromis reste limité à ce que sa politique autorise.
check=CONFORME si SELinux est en mode enforcing (/sys/fs/selinux/enforce = 1) ou si AppArmor est actif (/sys/module/apparmor/parameters/enabled = Y). SELinux en mode permissive ou aucun MAC : NON CONFORME.
fix=Debian/Ubuntu/SUSE : AppArmor (apparmor=1 security=apparmor, paquet apparmor-profiles). RHEL/Fedora : SELinux en enforcing. Arch : activer AppArmor (lsm=landlock,lockdown,yama,integrity,apparmor,bpf).
remark=Le contrôle vérifie l'activation, pas la couverture : AppArmor actif sans profil chargé est compté conforme ici (voir R45).
en.why=Unix discretionary access control lets each owner do as they please with their files and gives root full power. A MAC (SELinux, AppArmor) confines programs according to a policy: a compromised service stays limited to what its policy allows.
en.check=COMPLIANT if SELinux is in enforcing mode (/sys/fs/selinux/enforce = 1) or if AppArmor is active (/sys/module/apparmor/parameters/enabled = Y). SELinux in permissive mode or no MAC: NON-COMPLIANT.
en.fix=Debian/Ubuntu/SUSE: AppArmor (apparmor=1 security=apparmor, apparmor-profiles package). RHEL/Fedora: SELinux in enforcing mode. Arch: enable AppArmor (lsm=landlock,lockdown,yama,integrity,apparmor,bpf).
en.remark=The check verifies activation, not coverage: AppArmor active with no profile loaded counts as compliant here (see R45).
@R38
title=Créer un groupe dédié à l'usage de sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Un groupe dédié à l’usage de sudo doit être créé. Seuls les utilisateurs membres de ce groupe doivent avoir le droit d’exécuter sudo.
guide=Exemple de création d'un groupe sudo dédié Un cas envisageable est de créer un groupe dédié, par exemple sudogrp, et de lui attribuer les droits pour exécuter sudo. Seuls les membres de ce groupe pourront ainsi y faire appel :
guide=| # ls -al /usr/bin/sudo
guide=-rwsr -x---. 2 root sudogrp [...] /usr/bin/sudo
note.Attention=Cette modification peut être écrasée lors d’une mise à jour du paquet de sudo. Il est donc conseillé de vérifier les droits sur le fichier après une mise à jour, et réappliquer les bons droits au besoin. Cette opération peut être automatisée sur la plupart des gestionnaires de paquets 19 .
en.title=Creating a group dedicated to the use of sudo
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=A group dedicated to the use of sudo must be created. Only the members of this group should have the right to run sudo.
en.guide=Example of creating a dedicated sudo group A possible case is to create a dedicated group, for example sudogrp, which is assigned the rights to run sudo. Only the members of this group will be able to call it:
en.guide=| # ls -al /usr/bin/sudo
en.guide=-rwsr -x---. 2 root sudogrp [...] /usr/bin/sudo
en.note.Attention=This modification can be overwritten by an update of the sudo package. Thus, it is recommended to check the access rights of the file after an update and apply then again if needed. This operation can be automated with most package managers 19 .
why=Restreindre l'exécution de sudo à un groupe dédié empêche les autres utilisateurs d'exploiter une éventuelle faille de sudo (ex. Baron Samedit, CVE-2021-3156) pour devenir root.
check=Le binaire sudo réel (après résolution des liens) ne doit pas être exécutable par « les autres » (bit o+x absent) et son groupe ne doit pas être root.
fix=« groupadd sudogrp », « chgrp sudogrp /usr/bin/sudo », « chmod 4750 /usr/bin/sudo », puis ajouter les administrateurs au groupe. À réappliquer après chaque mise à jour du paquet (dpkg-statoverride, hook pacman).
remark=Les règles sudoers (%wheel, %sudo) ne suffisent pas : la faille visée est exploitée avant la lecture des règles.
en.why=Restricting sudo execution to a dedicated group prevents other users from exploiting a sudo flaw (e.g. Baron Samedit, CVE-2021-3156) to become root.
en.check=The real sudo binary (after resolving links) must not be executable by "others" (no o+x bit) and its group must not be root.
en.fix="groupadd sudogrp", "chgrp sudogrp /usr/bin/sudo", "chmod 4750 /usr/bin/sudo", then add the administrators to the group. Reapply after each package update (dpkg-statoverride, pacman hook).
en.remark=Sudoers rules (%wheel, %sudo) are not enough: the flaw in question is exploited before the rules are read.
@R39
title=Modifier les directives de configuration sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Les directives suivantes doivent être activées par défaut : noexec appliquer le tag NOEXEC par défaut sur les commandes requiretty imposer à l’utilisateur d’avoir un tty de login use_pty utiliser un pseudo-tty lorsqu’une commande est exécutée umask=0077 forcer umask à un masque plus restrictif ignore_dot ignorer le « . » dans $PATH env_reset réinitialiser les variables d’environnement
guide=Directives pour le fichier de configuration /etc/sudoers La liste des directives sont présentées telles que rencontrées dans le fichier de configuration /etc/sudoers :
guide=| Defaults noexec,requiretty,use_pty,umask = 0027
guide=| Defaults ignore_dot,env_reset
guide=Il est ensuite possible de surcharger la valeur par défaut si nécessaire lors de la définition d’un droit (1) ou pour tout un groupe (2).
guide=| myuser ALL = EXEC: /usr/bin/mycommand        # (1)
guide=| Defaults :% admins !noexec                   # (2)
en.title=Sudo configuration guidelines
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=The following guidelines must be enabled by default: noexec applies the NOEXEC tag by default on the commands; requiretty requires the user to have a tty login; use_pty uses a pseudo-tty when a command is executed; umask=0077 forces umask to a more restrictive mask; ignore_dot ignores the “.” in $PATH; env_reset resets the environment variables;
en.guide=Guidelines for the /etc/sudoers configuration file The list of directives are presented as encountered in the configuration /etc/sudoers:
en.guide=| Defaults noexec,requiretty,use_pty,umask = 0077
en.guide=| Defaults ignore_dot,env_reset
en.guide=Then, it is possible to override a default value if needed when an entry is added for a user (1) or for a group (2).
en.guide=| myuser ALL = EXEC: /usr/bin/mycommand         # (1)
en.guide=| Defaults :% admins !noexec                    # (2)
why=Ces directives limitent ce que peut faire une commande lancée par sudo : pas de sous-shell (noexec), terminal requis, isolement du terminal (use_pty), environnement nettoyé (env_reset), « . » ignoré dans le PATH, fichiers créés non lisibles par tous.
check=Les lignes Defaults de /etc/sudoers et /etc/sudoers.d/* sont analysées : noexec, requiretty, use_pty, ignore_dot, env_reset (actif par défaut dans sudo) doivent être actifs, et umask doit valoir 0077 ou 0027. PARTIEL si certaines sont présentes.
fix=Dans /etc/sudoers (via visudo) : « Defaults noexec,requiretty,use_pty,umask=0027 » et « Defaults ignore_dot,env_reset ». Lever noexec au cas par cas avec le tag EXEC: (voir R41).
remark=noexec casse les commandes qui lancent des sous-processus (gestionnaires de paquets, scripts, éditeurs) : il faut les lister explicitement avec EXEC:. Nécessite root (lecture de sudoers).
en.why=These directives limit what a command started through sudo can do: no sub-shell (noexec), terminal required, terminal isolation (use_pty), clean environment (env_reset), "." ignored in PATH, created files not readable by everyone.
en.check=The Defaults lines of /etc/sudoers and /etc/sudoers.d/* are parsed: noexec, requiretty, use_pty, ignore_dot, env_reset (enabled by default in sudo) must be active, and umask must be 0077 or 0027. PARTIAL if some are present.
en.fix=In /etc/sudoers (through visudo): "Defaults noexec,requiretty,use_pty,umask=0027" and "Defaults ignore_dot,env_reset". Lift noexec case by case with the EXEC: tag (see R41).
en.remark=noexec breaks commands that start sub-processes (package managers, scripts, editors): they must be listed explicitly with EXEC:. Requires root (reading sudoers).
@R40
title=Utiliser des utilisateurs cibles non-privilégiés pour les commandes sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Les utilisateurs cibles d’une règle doivent autant que possible être des utilisateurs non privilégiés (c’est-à-dire non root).
en.title=Using unprivileged users as target for sudo commands
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=The targeted users of a rule should be, as much as possible, non privileged users (i.e.: non root).
why=Une règle sudo qui donne root (ou ALL) donne tous les privilèges. Viser un compte non privilégié (ex. le compte du service) limite l'impact d'une erreur ou d'un abus.
check=Comptage des règles sudo (hors Defaults et alias) dont la cible est root ou ALL, ou implicite (sans parenthèses = root). Aucune : CONFORME ; sinon « A VERIFIER », car certaines règles root sont nécessaires.
fix=Remplacer les règles « (root) » par « (svc) » quand la tâche le permet : « alice ALL = (postgres) /usr/bin/psql ».
en.why=A sudo rule granting root (or ALL) grants every privilege. Targeting an unprivileged account (e.g. the service account) limits the impact of a mistake or of abuse.
en.check=Counts the sudo rules (excluding Defaults and aliases) whose target is root or ALL, or implicit (no parentheses = root). None: COMPLIANT; otherwise "TO CHECK", since some root rules are necessary.
en.fix=Replace "(root)" rules with "(svc)" when the task allows it: "alice ALL = (postgres) /usr/bin/psql".
@R41
title=Limiter l'utilisation de commandes nécessitant la directive EXEC
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Les commandes nécessitant l’exécution de sous-processus, directive EXEC doivent être explicitement listées et réduites autant que possible au strict minimum.
en.title=Limiting the number of commands requiring the use of the EXEC directive
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=The commands requiring the execution of sub-processes, EXEC directive must be explicitly listed and their use should be reduced to a strict minimum.
why=La directive EXEC autorise une commande sudo à lancer des sous-processus. Pour un programme qui permet d'exécuter un shell (less, vi, find -exec…), cela revient à donner root.
check=noexec doit être appliqué par défaut (Defaults noexec), sinon NON CONFORME. Si oui, les règles portant le tag EXEC: sont comptées : aucune → CONFORME ; sinon « A VERIFIER » (à justifier une par une).
fix=Ajouter « Defaults noexec » et n'utiliser « EXEC: » que pour les commandes qui en ont réellement besoin.
en.why=The EXEC directive allows a sudo command to start sub-processes. For a program able to run a shell (less, vi, find -exec…), this amounts to granting root.
en.check=noexec must be applied by default (Defaults noexec), otherwise NON-COMPLIANT. If so, rules carrying the EXEC: tag are counted: none → COMPLIANT; otherwise "TO CHECK" (to be justified one by one).
en.fix=Add "Defaults noexec" and use "EXEC:" only for commands that really need it.
@R42
title=Bannir les négations dans les spécifications sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Les spécifications de commande ne doivent pas faire intervenir de négation.
en.title=Banishing the negations in sudo policies
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=Policies applied by sudo through the sudoers file should not involve any negation.
why=Une négation (« ALL, !/bin/su ») est triviale à contourner : copier ou renommer le binaire, utiliser un autre interpréteur. Elle donne une fausse impression de restriction.
check=Recherche d'un « ! » dans la partie commandes des règles sudo (hors Defaults et alias). Présent : NON CONFORME.
fix=Réécrire la règle en liste blanche : énumérer les commandes autorisées au lieu d'exclure les interdites.
en.why=A negation ("ALL, !/bin/su") is trivial to bypass: copy or rename the binary, use another interpreter. It gives a false sense of restriction.
en.check=Looks for a "!" in the command part of sudo rules (excluding Defaults and aliases). Present: NON-COMPLIANT.
en.fix=Rewrite the rule as an allow list: enumerate permitted commands instead of excluding forbidden ones.
@R43
title=Préciser les arguments dans les spécifications sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=Toutes les commandes du fichier de configuration sudoers doivent préciser strictement les arguments autorisés à être utilisés pour un utilisateur donné. L’usage de * (wildcard) dans les règles doit être autant que possible évité. L’absence d’arguments auprès d’une commande doit être spécifiée par la présence d’une chaîne vide ("").
note.Exemple=Sur certains systèmes, les évènements noyau ne sont accessibles que par root. Si un utilisateur doit néanmoins posséder les privilèges lui permettant de les afficher, il faut restreindre ses arguments afin d’éviter qu’il puisse lire des fichiers arbitraires au travers de l’option --file : user ALL = dmesg ""
note.Attention=Il est important de noter que permettre à un utilisateur non privilégié d’exécuter sous l’identité root un logiciel susceptible de réaliser une écriture arbitraire (rendue possible par l’écriture trop laxiste d’une règle) reviendra dans les faits à donner à cet utilisateur les privilèges de root car celui-ci pourra, par diverses méthodes (manipulation des fichiers de mots de passe, modification de binaires setuid root…), obtenir les privilèges de root sans le contrôle d’accès et d’exécution que permet sudo.
en.title=Defining the arguments in sudo specifications
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=All commands in the sudoers configuration file must strictly specify the arguments allowed to be used for a given user. The use of * (wildcard) in the rules should be avoided as much as possible. The absence of arguments in a command must be specified by the presence of an empty
en.guide=chain ("").
en.note.Exemple=On some systems, the kernel events are only accessible by root. If a user nevertheless must have the privileges to read them, it is necessary to restrict his arguments in order to prevent the user from reading any arbitrary file through the --file option: user ALL = dmesg ""
en.note.Attention=It is important to note that allowing an unprivileged user to run under the root identity a software susceptible of making an arbitrary write (made possible by a laxist rule) is somehow giving root privileges to this user because this one could, by different methods (handling of password files, modification of setuid root binary,…) obtain the root privileges without the access control and enforcement that sudo allows.
why=Une commande autorisée sans arguments précis peut être détournée : « sudo less » permet de lancer un shell, « sudo cp * » de remplacer /etc/shadow. ALL revient à donner root sans restriction.
check=Dans les règles sudo : comptage des règles autorisant toute commande (ALL), après retrait de la cible « (…) » et des tags NOPASSWD:/EXEC:…, et des règles contenant le joker « * ». Au moins une : NON CONFORME.
fix=Préciser chaque commande et ses arguments ; pour une commande sans argument, ajouter "" (ex. « user ALL = /usr/bin/dmesg "" »). Pour les administrateurs complets, documenter l'exception.
remark=La règle par défaut « %wheel ALL=(ALL:ALL) ALL » (ou %sudo) est comptée non conforme : c'est le cas sur la plupart des postes, et c'est souvent un écart assumé pour les administrateurs.
en.why=A command allowed without precise arguments can be abused: "sudo less" can start a shell, "sudo cp *" can replace /etc/shadow. ALL amounts to granting root without restriction.
en.check=In sudo rules: counts rules allowing any command (ALL), after removing the "(…)" target and the NOPASSWD:/EXEC:… tags, and rules containing the "*" wildcard. At least one: NON-COMPLIANT.
en.fix=Specify each command and its arguments; for a command without arguments, add "" (e.g. "user ALL = /usr/bin/dmesg """). For full administrators, document the exception.
en.remark=The default rule "%wheel ALL=(ALL:ALL) ALL" (or %sudo) counts as non-compliant: this is the case on most machines, and it is often an accepted deviation for administrators.
@R44
title=Éditer les fichiers de manière sécurisée avec sudo
section=6.3.1
section_title=Modèle traditionnel Unix
chapter=6. Configuration système
guide=L’édition d’un fichier par sudo doit être réalisée au travers de l’éditeur de texte sudoedit.
en.title=Editing files securely with sudo
en.section_title=Unix traditional model
en.chapter=6. System configuration
en.guide=A file requiring sudo to be edited must be edited through the sudoedit command.
why=Un éditeur lancé avec sudo s'exécute en root et permet d'ouvrir n'importe quel fichier ou de lancer un shell (:!sh dans vi). sudoedit fait éditer une copie temporaire avec les droits de l'utilisateur.
check=Recherche dans les règles sudo d'un éditeur appelé directement par son chemin (vi, vim, nvim, view, nano, emacs, ed, joe, mcedit, pico, jed). Trouvé : NON CONFORME.
fix=Remplacer « /usr/bin/vim /etc/nginx/nginx.conf » par « sudoedit /etc/nginx/nginx.conf » dans la règle.
en.why=An editor started with sudo runs as root and can open any file or start a shell (:!sh in vi). sudoedit edits a temporary copy with the user's rights.
en.check=Looks in sudo rules for an editor called directly by its path (vi, vim, nvim, view, nano, emacs, ed, joe, mcedit, pico, jed). Found: NON-COMPLIANT.
en.fix=Replace "/usr/bin/vim /etc/nginx/nginx.conf" with "sudoedit /etc/nginx/nginx.conf" in the rule.
@R45
title=Activer les profils de sécurité AppArmor
section=6.3.2
section_title=AppArmor
chapter=6. Configuration système
guide=Tout profil de sécurité AppArmor présent sur le système doit être activé en mode enforce par défaut quand la distribution en offre le support et qu’elle n’exploite pas de module de sécurité autre que AppArmor.
note.Information=Sur les distributions GNU/Linux récentes, AppArmor est activé par défaut. Pour s’assurer que AppArmor est bien actif, utiliser aa-status :
note.Information=| # aa-status
note.Information=apparmor module is loaded. 40 profiles are loaded. 23 profiles are in enforce mode. ... 14 processes have profiles defined. 12 processes are in enforce mode. ... 0 processes are unconfined but have a profile defined.
note.Information=Il faut notamment vérifier que les processus en cours d’exécution sur le système et pour lesquels un profil est déclaré soient confinés en mode enforce par AppArmor.
en.title=Activating AppArmor security profiles
en.section_title=AppArmor
en.chapter=6. System configuration
en.guide=Any AppArmor security profile present on the system must be enabled in enforce mode by default when the distribution supports it and does not use any other security module than AppArmor.
en.note.Information=On recent GNU/Linux distributions, AppArmor is enabled by default. To make sure that AppArmor is active, use aa-status:
en.note.Information=| # aa-status
en.note.Information=apparmor module is loaded. 40 profiles are loaded. 23 profiles are in enforce mode. ... 14 processes have profiles defined. 12 processes are in enforce mode. ... 0 processes are unconfined but have a profile defined.
en.note.Information=In particular, it is necessary to verify that the processes currently running on the system and for which a profile is declared are confined in enforce mode by AppArmor.
why=Un profil AppArmor en mode complain ne bloque rien, il journalise seulement. Pour protéger réellement, les profils présents doivent être en mode enforce.
check=N/A si SELinux est utilisé ou si AppArmor n'est pas supporté. AppArmor désactivé : NON CONFORME. Sinon, lecture de /sys/kernel/security/apparmor/profiles : aucun profil chargé, des profils en mode complain, ou des processus non confinés malgré un profil (aa-status) → NON CONFORME.
check=Pour prioriser, le constat précise les profils en mode complain dont le programme est installé : le chemin d'attache est lu dans les déclarations de /etc/apparmor.d (alternatives {a,b}, variables @{bin}, @{sbin}, @{lib} et jokers développés). Les profils sans chemin (ex. unprivileged_userns) sont comptés à part. Les profils en mode « unconfined », volontairement non confinants, ne sont pas comptés.
fix=« aa-enforce /etc/apparmor.d/* » après une phase de test en complain ; installer apparmor-profiles pour couvrir plus de services.
en.why=An AppArmor profile in complain mode blocks nothing, it only logs. To really protect, loaded profiles must be in enforce mode.
en.check=N/A if SELinux is used or AppArmor is not supported. AppArmor disabled: NON-COMPLIANT. Otherwise /sys/kernel/security/apparmor/profiles is read: no profile loaded, profiles in complain mode, or unconfined processes despite a profile (aa-status) → NON-COMPLIANT.
en.check=To help prioritise, the finding names the complain-mode profiles whose program is installed: the attachment path is read from the declarations in /etc/apparmor.d ({a,b} alternatives, @{bin}, @{sbin}, @{lib} variables and wildcards expanded). Profiles without a path (e.g. unprivileged_userns) are counted separately. Profiles in "unconfined" mode, deliberately non-confining, are not counted.
en.fix="aa-enforce /etc/apparmor.d/*" after a test phase in complain mode; install apparmor-profiles to cover more services.
@R46
title=Activer SELinux avec la politique targeted
section=6.3.3
section_title=SELinux
chapter=6. Configuration système
guide=Il est recommandé d’activer SELinux en mode enforcing et d’utiliser la politique targeted quand la distribution en offre le support et qu’elle n’exploite pas de module de sécurité autre que SELinux.
note.Information=L’activation de SELinux avec la politique targeted passe généralement par les étapes suivantes : 1. Vérifier la valeur des variables SELINUX et SELINUXTYPE dans le fichier de configuration /etc/selinux/config :
note.Information=| # grep ^SELINUX /etc/selinux/config
note.Information=SELINUX=enforcing SELINUXTYPE=targeted
note.Information=2. Si la valeur de SELINUX n’est pas enforcing ou si la valeur de SELINUXTYPE n’est pas targeted (ou default), éditer le fichier pour les corriger.
note.Information=3. Si SELinux n’était pas en mode enforcing, il est nécessaire de vérifier que des labels SELinux sont correctement attribués aux fichiers sur l’ensemble du système. Cette vérification peut être programmée pour être exécutée de façon automatique au prochain démarrage avec la commande :
note.Information=| # fixfiles onboot
note.Information=4. Si la politique utilisée n’était pas la politique targeted, recharger la politique utilisée par le noyau avec la commande :
note.Information=| # semodule -R
note.Information=5. Il peut s’avérer nécessaire de redémarrer le système pour que le changement de politique ou l’activation de SELinux soient correctement pris en compte.
note.Information=6. Enfin, pour s’assurer que SELinux est actif et avec les bons paramètres :
note.Information=| # sestatus
note.Information=SELinux status: enabled ... Loaded policy name: targeted Current mode: enforcing ...
en.title=Activating SELinux with the targeted policy
en.section_title=SELinux
en.chapter=6. System configuration
en.guide=It is recommended to enable SELinux in enforcing mode and to use the targeted policy when the distribution supports it and does not use any other security module than SELinux.
en.note.Information=Activating SELinux with the targeted policy generally involves the following steps: 1. Check the value of the SELINUX and SELINUXTYPE variables in the /etc/selinux/config configuration file:
en.note.Information=| # grep ^SELINUX /etc/selinux/config
en.note.Information=SELINUX=enforcing SELINUXTYPE=targeted
en.note.Information=2. If the value of SELINUX is not enforcing or if the value of SELINUXTYPE is not targeted (or default), edit the file to correct them.
en.note.Information=3. If SELinux was not in enforcing mode, it is necessary to verify that SELinux labels are correctly assigned to files system-wide. This check can be programmed to be executed automatically at the next start with the command:
en.note.Information=| # fixfiles onboot
en.note.Information=4. If the policy used was not the targeted policy, reload the policy used by the kernel with the command:
en.note.Information=| # semodule -R
en.note.Information=5. It may be necessary to reboot the system for the policy change or SELinux activation to take effect.
en.note.Information=6. Finally, to make sure that SELinux is active and with the correct settings:
en.note.Information=| # sestatus
en.note.Information=SELinux status: enabled ... Loaded policy name: targeted Current mode: enforcing ...
why=SELinux en mode enforcing avec la politique targeted confine les services réseau et système de la distribution, en laissant les utilisateurs non confinés : c'est le meilleur compromis sécurité/compatibilité.
check=N/A si AppArmor est utilisé ou si SELinux n'est pas supporté. Sinon, le mode courant doit être enforcing et /etc/selinux/config doit contenir SELINUX=enforcing et SELINUXTYPE=targeted (ou default).
fix=Dans /etc/selinux/config : SELINUX=enforcing, SELINUXTYPE=targeted, puis « fixfiles onboot » et redémarrer.
en.why=SELinux in enforcing mode with the targeted policy confines the distribution's network and system services while leaving users unconfined: the best security/compatibility trade-off.
en.check=N/A if AppArmor is used or SELinux is not supported. Otherwise the current mode must be enforcing and /etc/selinux/config must contain SELINUX=enforcing and SELINUXTYPE=targeted (or default).
en.fix=In /etc/selinux/config: SELINUX=enforcing, SELINUXTYPE=targeted, then "fixfiles onboot" and reboot.
@R47
title=Confiner les utilisateurs interactifs non privilégiés
section=6.3.3
section_title=SELinux
chapter=6. Configuration système
guide=Les utilisateurs interactifs non privilégiés d’un système doivent être confinés en leur associant un utilisateur SELinux confiné.
en.title=Containing the unprivileged interactive users
en.section_title=SELinux
en.chapter=6. System configuration
en.guide=Unprivileged interactive users of the system should be confined by associating them with a confined SELinux user.
why=Par défaut, les utilisateurs SELinux sont « unconfined_u » : SELinux ne les limite pas. Les associer à un utilisateur confiné (user_u, staff_u) restreint ce qu'ils peuvent faire, même en cas de compromission.
check=N/A sans SELinux. Avec semanage : l'association par défaut (__default__ dans « semanage login -l ») ne doit pas être unconfined_u. Sans semanage : « A VERIFIER ».
fix=« semanage login -m -s user_u -r s0 __default__ » ; pour les administrateurs, « semanage login -a -s staff_u alice ».
en.why=By default SELinux users are "unconfined_u": SELinux does not restrict them. Mapping them to a confined user (user_u, staff_u) restricts what they can do, even if compromised.
en.check=N/A without SELinux. With semanage: the default mapping (__default__ in "semanage login -l") must not be unconfined_u. Without semanage: "TO CHECK".
en.fix="semanage login -m -s user_u -r s0 __default__"; for administrators, "semanage login -a -s staff_u alice".
@R48
title=Paramétrer les variables SELinux
section=6.3.3
section_title=SELinux
chapter=6. Configuration système
guide=Il est recommandé d’appliquer les politiques de sécurité suivantes :
guide=• Interdit aux processus de rendre exécutable leur tas - heap - ;
guide=• Interdit aux processus d’avoir une zone mémoire avec des droits en écriture - w - et en exécution - x - ;
guide=• Interdit aux processus le droit de rendre leur pile - stack - exécutable ;
guide=• Interdit le chargement dynamique des modules par n’importe quel processus ;
guide=• Interdit les logins SSH de se connecter directement en rôle sysadmin.
note.Exemple=Sur les distributions dérivées de Debian, l’application de ces politiques de sécurité passe par la modification, avec la commande setsebool, des valeurs par défaut des variables suivantes :
note.Exemple=| #setsebool      -P allow_execheap=off
note.Exemple=| #setsebool      -P allow_execmem=off
note.Exemple=| #setsebool      -P allow_execstack=off
note.Exemple=| #setsebool      -P secure_mode_insmod = on
note.Exemple=| #setsebool      -P ssh_sysadm_login=off
en.title=Setting up the SELinux variables
en.section_title=SELinux
en.chapter=6. System configuration
en.guide=It is recommended to apply the following security policies:
en.guide=• Prevent processes to make their heap executable;
en.guide=• Prevent processes to have a memory area with rights w (write) and x (execute);
en.guide=• Prevent process to make their stack executable;
en.guide=• Prevent dynamic loading of modules by any process;
en.guide=• Prevent SSH logins to connect directly in sysadmin role.
en.note.Exemple=For distributions derived from Debian, modifying these security policies involves modifying the default values of the following variables with the setsebool command:
en.note.Exemple=| #setsebool   -P allow_execheap=off
en.note.Exemple=| #setsebool   -P allow_execmem=off
en.note.Exemple=| #setsebool   -P allow_execstack=off
en.note.Exemple=| #setsebool   -P secure_mode_insmod = on
en.note.Exemple=| #setsebool   -P ssh_sysadm_login=off
why=Ces booléens SELinux interdisent les mémoires exécutables (tas, pile, zones W+X), le chargement dynamique de modules, et la connexion SSH directe en rôle sysadmin : autant de techniques d'exploitation courantes.
check=N/A sans SELinux. Lecture de /sys/fs/selinux/booleans/ : allow_execheap ou selinuxuser_execheap = 0, allow_execmem = 0 ou deny_execmem = 1, allow_execstack ou selinuxuser_execstack = 0, secure_mode_insmod = 1, ssh_sysadm_login = 0. Les booléens absents de la politique ne sont pas comptés.
fix=« setsebool -P deny_execmem=1 selinuxuser_execheap=0 selinuxuser_execstack=0 secure_mode_insmod=1 ssh_sysadm_login=0 ».
remark=deny_execmem=1 casse les programmes avec JIT (navigateurs, Java, Node.js) : à réserver aux serveurs.
en.why=These SELinux booleans forbid executable memory (heap, stack, W+X areas), dynamic module loading, and direct SSH login in the sysadm role: all common exploitation techniques.
en.check=N/A without SELinux. Reads /sys/fs/selinux/booleans/: allow_execheap or selinuxuser_execheap = 0, allow_execmem = 0 or deny_execmem = 1, allow_execstack or selinuxuser_execstack = 0, secure_mode_insmod = 1, ssh_sysadm_login = 0. Booleans missing from the policy are not counted.
en.fix="setsebool -P deny_execmem=1 selinuxuser_execheap=0 selinuxuser_execstack=0 secure_mode_insmod=1 ssh_sysadm_login=0".
en.remark=deny_execmem=1 breaks programs with a JIT (browsers, Java, Node.js): reserve it for servers.
@R49
title=Désinstaller les outils de débogage de politique SELinux
section=6.3.3
section_title=SELinux
chapter=6. Configuration système
guide=Les outils de manipulation et de débogage de politique SELinux ne doivent pas être installés sur une machine en production.
note.Attention=Le service setroubleshootd doit être désactivé et les paquets suivants désinstallés :
note.Attention=• setroubleshoot,
note.Attention=• setroubleshoot-server,
note.Attention=• setroubleshoot-plugins.
en.title=Uninstalling SELinux Policy Debugging Tools
en.section_title=SELinux
en.chapter=6. System configuration
en.guide=SELinux policy manipulation and debugging tools should not be installed on a production machine.
en.note.Attention=The setroubleshootd service must be disabled and the following packages uninstalled:
en.note.Attention=• setroubleshoot;
en.note.Attention=• setroubleshoot-server;
en.note.Attention=• setroubleshoot-plugins;
why=Les outils de débogage de politique (setroubleshoot) analysent les refus SELinux et proposent des règles pour les autoriser : en production, ils facilitent l'affaiblissement de la politique et augmentent la surface d'attaque.
check=setroubleshoot installé (/usr/sbin/setroubleshootd, /usr/bin/sealert) ou actif : NON CONFORME. Absent : CONFORME si SELinux est actif, N/A sinon.
fix=« dnf remove setroubleshoot setroubleshoot-server setroubleshoot-plugins ».
en.why=Policy debugging tools (setroubleshoot) analyse SELinux denials and suggest rules to allow them: in production they make it easier to weaken the policy and increase the attack surface.
en.check=setroubleshoot installed (/usr/sbin/setroubleshootd, /usr/bin/sealert) or running: NON-COMPLIANT. Missing: COMPLIANT if SELinux is active, N/A otherwise.
en.fix="dnf remove setroubleshoot setroubleshoot-server setroubleshoot-plugins".
@R50
title=Restreindre les droits d'accès aux fichiers et aux répertoires sensibles
section=6.4.1
section_title=Fichiers et répertoires sensibles
chapter=6. Configuration système
guide=Les fichiers et les répertoires sensibles ne doivent être lisibles que par les utilisateurs ayant le strict besoin d’en connaître.
note.Information=Le schéma d’analyse des fichiers ou répertoires sensibles est le suivant : 1. les fichiers ou répertoires sensibles système doivent avoir comme propriétaire root afin d’éviter tout changement de droit par un utilisateur non privilégié ;
note.Information=2. les fichiers ou répertoires sensibles accessibles à un utilisateur différent de root (par exemple, la base des mots de passe d’un serveur Web) doivent avoir comme propriétaire cet utilisateur (par exemple, l’utilisateur associé au serveur Web) qui doit être membre d’un groupe dédié (par exemple, le groupe www-group) et qui aura un droit d’accès en lecture seule à ce fichier ou répertoire ;
note.Information=3. le reste des utilisateurs ne doit posséder aucun droit sur les fichiers ou répertoires sensibles.
en.title=Limiting the rights to access sensitive files and directories
en.section_title=Sensitive files and directories
en.chapter=6. System configuration
en.guide=Sensitive files and directories should only be readable by users with strict need to know.
en.note.Information=The analysis scheme for sensitive files or directories is as follows: 1. sensitive system files or directories must have as owner root in order to prevent any change of rights by an unprivileged user;
en.note.Information=2. sensitive files or directories accessible to a user other than root (for example, the password base of a Web server) must have as owner that user (for example, the user associated with the Web server) who must be a member of a dedicated group (for example, the www-group) and who will have read-only access to that file or directory;
en.note.Information=3. the rest of the users should not have any rights to the sensitive files or directories.
why=Les fichiers d'authentification (shadow), de privilèges (sudoers) et les clés privées (clés d'hôte SSH) ne doivent être lisibles que par ceux qui en ont besoin : leur lecture permet de casser des mots de passe ou d'usurper le serveur.
check=Droits et propriétaires vérifiés avec stat :
check=• /etc/shadow, /etc/gshadow (et leurs sauvegardes -) : root, groupe root ou shadow, 640 maximum ;
check=• /etc/passwd, /etc/group : root:root, 644 maximum ;
check=• /etc/sudoers, /etc/sudoers.d/*, /etc/security/opasswd : root, 750 maximum ;
check=• /etc/ssh/ssh_host_*_key : root, 740 maximum ;
check=• /root : 770 maximum ;
check=• grub.cfg contenant un mot de passe : 700 maximum.
fix=« chmod 640 /etc/shadow /etc/gshadow », « chmod 600 /etc/ssh/ssh_host_*_key », « chmod 700 /root », « chmod 440 /etc/sudoers ».
en.why=Authentication files (shadow), privilege files (sudoers) and private keys (SSH host keys) must be readable only by those who need them: reading them allows cracking passwords or impersonating the server.
en.check=Rights and owners checked with stat:
en.check=• /etc/shadow, /etc/gshadow (and their - backups): root, group root or shadow, 640 at most;
en.check=• /etc/passwd, /etc/group: root:root, 644 at most;
en.check=• /etc/sudoers, /etc/sudoers.d/*, /etc/security/opasswd: root, 750 at most;
en.check=• /etc/ssh/ssh_host_*_key: root, 740 at most;
en.check=• /root: 770 at most;
en.check=• grub.cfg containing a password: 700 at most.
en.fix="chmod 640 /etc/shadow /etc/gshadow", "chmod 600 /etc/ssh/ssh_host_*_key", "chmod 700 /root", "chmod 440 /etc/sudoers".
@R51
title=Changer les secrets et droits d'accès dès l'installation
section=6.4.1
section_title=Fichiers et répertoires sensibles
chapter=6. Configuration système
guide=Tous les fichiers sensibles et ceux qui concourent aux mécanismes d’authentification doivent être mis en place dès l’installation du système. Si des secrets par défaut sont préconfigurés, ils doivent alors être remplacés pendant, ou juste après, la phase d’installation du système.
en.title=Changing the secrets and access rights as soon as possible
en.section_title=Sensitive files and directories
en.chapter=6. System configuration
en.guide=All sensitive files and those which contribute to the authentication mechanisms must be in place as soon as the system is installed. If default secrets are preconfigured, they must then be replaced during, or immediately after, the installation phase of the system.
why=Des secrets par défaut (mot de passe d'installation, clés d'exemple, certificats de test) sont connus publiquement ou partagés entre machines clonées.
check=Non vérifiable automatiquement. Toujours « A VERIFIER ».
fix=Après installation ou clonage : régénérer les clés SSH d'hôte (ssh-keygen -A après suppression des anciennes), /etc/machine-id, les certificats, et changer tous les mots de passe par défaut.
en.why=Default secrets (installation password, sample keys, test certificates) are publicly known or shared between cloned machines.
en.check=Cannot be checked automatically. Always "TO CHECK".
en.fix=After installation or cloning: regenerate the SSH host keys (ssh-keygen -A after deleting the old ones), /etc/machine-id and certificates, and change every default password.
@R52
title=Restreindre les accès aux sockets et aux pipes nommées
section=6.4.2
section_title=Fichiers IPC nommés, sockets ou pipes
chapter=6. Configuration système
guide=Les sockets et pipes nommées doivent être protégées en accès par un répertoire possédant des droits appropriés. Les droits de la socket ou du pipe nommé doivent également restreindre les accès.
note.Information=Plusieurs commandes permettent d’obtenir des informations sur les sockets en cours d’utilisation sur le système. Suivant la politique de sécurité appliquée et les modules chargés, le résultat affiché peut ne pas être exhaustif. Les commandes suivantes listent l’ensemble des sockets et les informations des processus associées pour des sockets locales :
note.Information=| # sockstat
note.Information=| # ss -xp
note.Information=La commande suivante liste les renseignements sur l’utilisation des ressources IPC :
note.Information=| # ipcs
note.Information=La commande suivante liste l’ensemble des mémoires virtuelles partagées par les processus et leurs droits d’accès associés :
note.Information=| # ls /dev/shm
note.Information=La commande suivante permet d’obtenir des informations détaillées sur les I/O et IPC pour les processus du système :
note.Information=| # lsof
note.Attention=Les sockets locales ne doivent pas être créées à la racine d’un répertoire temporaire accessible en écriture à tous.
en.title=Securing access for named sockets and pipes
en.section_title=Named IPC, sockets or pipes
en.chapter=6. System configuration
en.guide=Named pipes and sockets must be protected by a directory with appropriate rights. The rights on the socket itself must also restrain the access.
en.note.Information=Multiple commands allow to get information about sockets in use on the system. According to the applied security policy and the loaded modules, the displayed result may not be exhaustive. The following commands list all sockets and give information of associated processes
en.note.Information=for local sockets:
en.note.Information=| # sockstat
en.note.Information=| # ss -xp
en.note.Information=The following command lists the resource usage information for IPC:
en.note.Information=| # ipcs
en.note.Information=The following command lists all virtual memories shared by processes and their associated access rights:
en.note.Information=| # ls /dev/shm
en.note.Information=The following command provides detailed information on the I/O and IPC for system processes:
en.note.Information=| # lsof
en.note.Attention=Local sockets should not be created at the root of a temporary directory accessible in writing to everyone.
why=Une socket ou un pipe nommé créé directement dans un répertoire partagé (/tmp) peut être usurpé, remplacé ou ouvert par d'autres utilisateurs. Il doit être protégé par un répertoire dédié aux droits restreints.
check=Recherche de sockets et de pipes à la racine de /tmp, /var/tmp et /dev/shm (find -maxdepth 1 -type s ou -type p). Présents : NON CONFORME.
fix=Créer les sockets dans un répertoire dédié (/run/<service>/, RuntimeDirectory= dans systemd) en mode 700 ou 750.
remark=Seule la racine des répertoires temporaires est examinée : les sous-répertoires (ex. /tmp/.X11-unix, géré par le système) et les droits des sockets elles-mêmes ne sont pas évalués.
en.why=A socket or named pipe created directly in a shared directory (/tmp) can be spoofed, replaced or opened by other users. It must be protected by a dedicated directory with restricted rights.
en.check=Looks for sockets and pipes at the top level of /tmp, /var/tmp and /dev/shm (find -maxdepth 1 -type s or -type p). Present: NON-COMPLIANT.
en.fix=Create sockets in a dedicated directory (/run/<service>/, RuntimeDirectory= in systemd) with mode 700 or 750.
en.remark=Only the top level of temporary directories is examined: subdirectories (e.g. /tmp/.X11-unix, managed by the system) and the rights of the sockets themselves are not assessed.
@R53
title=Éviter les fichiers ou répertoires sans utilisateur ou sans groupe connu
section=6.4.3
section_title=Droits d’accès
chapter=6. Configuration système
guide=Les fichiers ou répertoires sans utilisateur ou groupe identifiable par le système doivent être analysés et éventuellement corrigés afin d’avoir un propriétaire ou un groupe connu du système.
note.Information=La commande suivante permet de lister l’ensemble des fichiers qui n’ont plus d’utilisateur ou de groupe associé :
note.Information=| # find / -type f \( -nouser -o -nogroup \) -ls 2>/dev/null
en.title=Avoiding files or directories without a known user or group
en.section_title=Access rights
en.chapter=6. System configuration
en.guide=Files or directories without a user or group identifiable by the system must be analyzed and possibly corrected in order to have a known owner or group of the system.
en.note.Information=The following command lists all the files that no longer have an associated user or group:
en.note.Information=| # find / -type f \( -nouser -o -nogroup \) -ls 2>/dev/null
why=Un fichier sans propriétaire connu (UID ou GID absent de la base des comptes) peut être attribué à un futur compte créé avec cet identifiant. C'est souvent aussi le signe d'une archive extraite telle quelle ou d'un compte supprimé.
check=Parcours des systèmes de fichiers locaux (find -xdev), en excluant /proc, /sys, /home par défaut, les snapshots (.snapshots) et les stockages de conteneurs (/var/lib/docker, containerd, containers, lxc, lxd, incus, machines, waydroid).
check=Avec find GNU, les UID et GID numériques de chaque fichier sont comparés à la liste des comptes (getent passwd et group), énumérée une seule fois. Au moins un fichier orphelin : NON CONFORME (10 premiers listés).
fix=« chown root:root fichier » ou attribution au bon compte ; ou suppression. Typiquement : « chown -R root:root /usr/local » après extraction d'une archive.
remark=Contrôle long et réservé à root. --scan-home inclut /home, -s restreint les chemins, -f l'ignore. Les conteneurs sont exclus car leurs UID sont décalés par conception.
en.why=A file without a known owner (UID or GID missing from the account database) may be attributed to a future account created with that ID. It is often also the sign of an archive extracted as is or of a deleted account.
en.check=Walks the local file systems (find -xdev), excluding /proc, /sys, /home by default, snapshots (.snapshots) and container stores (/var/lib/docker, containerd, containers, lxc, lxd, incus, machines, waydroid).
en.check=With GNU find, the numeric UID and GID of each file are compared with the account list (getent passwd and group), enumerated once. At least one orphan file: NON-COMPLIANT (first 10 listed).
en.fix="chown root:root file" or assignment to the right account; or deletion. Typically: "chown -R root:root /usr/local" after extracting an archive.
en.remark=Long check, root only. --scan-home includes /home, -s restricts the paths, -f skips it. Containers are excluded because their UIDs are shifted by design.
@R54
title=Activer le sticky bit sur les répertoires inscriptibles
section=6.4.3
section_title=Droits d’accès
chapter=6. Configuration système
guide=Tous les répertoires accessibles en écriture par tous doivent avoir le sticky bit positionné.
note.Attention=Il faut aussi s’assurer que le propriétaire du répertoire est bien root, sans quoi l’utilisateur propriétaire pourra à loisir modifier son contenu et ce malgré le sticky bit.
note.Information=la commande suivante permet de lister l’ensemble des répertoires modifiables par tous et sans sticky bit :
note.Information=| # find / -type d \( -perm -0002 -a \! -perm -1000 \) -ls 2>/dev/null
note.Information=La commande suivante permet de lister l’ensemble des répertoires modifiables par tous et dont le propriétaire n’est pas root :
note.Information=| # find / -type d -perm -0002 -a \! -uid 0 -ls 2>/dev/null
en.title=Setting the sticky bit on the writable directories
en.section_title=Access rights
en.chapter=6. System configuration
en.guide=All directories that are writable by all must have the sticky bit applied.
en.note.Attention=It is also necessary to ensure that the owner of the directory is root, otherwise the owner will be able to modify its content at will, despite the sticky bit.
en.note.Information=The following command lists all the directories that can be modified by all and without a sticky bit:
en.note.Information=| # find / -type d \( -perm -0002 -a \! -perm -1000 \) -ls 2>/dev/null
en.note.Information=The following command lists all the directories that can be modified by anyone and whose owner is not root:
en.note.Information=| # find / -type d -perm -0002 -a \! -uid 0 -ls 2>/dev/null
why=Dans un répertoire inscriptible par tous sans sticky bit, n'importe qui peut supprimer ou renommer les fichiers des autres. Le guide exige aussi que ces répertoires appartiennent à root.
check=Pendant le même parcours que R53, chaque répertoire inscriptible par tous (o+w) doit avoir le sticky bit (mode 1xxx) et appartenir à root. Les deux types d'écarts sont listés séparément.
fix=« chmod +t répertoire » et « chown root répertoire », ou retirer l'écriture pour les autres : « chmod o-w répertoire ».
remark=Mêmes exclusions et options que R53.
en.why=In a world-writable directory without the sticky bit, anyone can delete or rename other people's files. The guide also requires these directories to be owned by root.
en.check=During the same walk as R53, every world-writable directory (o+w) must have the sticky bit (mode 1xxx) and be owned by root. Both kinds of deviation are listed separately.
en.fix="chmod +t directory" and "chown root directory", or remove write access for others: "chmod o-w directory".
en.remark=Same exclusions and options as R53.
@R55
title=Séparer les répertoires temporaires des utilisateurs
section=6.4.3
section_title=Droits d’accès
chapter=6. Configuration système
guide=Chaque utilisateur ou application doit posséder son propre répertoire temporaire et en disposer exclusivement.
note.Information=Sur les distributions GNU/Linux récentes, la méthode la plus directe pour créer un répertoire temporaire propre à chaque utilisateur est d’utiliser des modules PAM (Pluggable Authentication Module ou module d’authentification enfichable), tels que pam_mktemp et pam_namespace détaillés au paragraphe 7.2.1.
en.title=Dedicating temporary directories to users
en.section_title=Access rights
en.chapter=6. System configuration
en.guide=Each user or application must have their own temporary directory and dispose of it exclusively.
en.note.Information=On recent GNU/Linux distributions, the most direct method to create a temporary directory specific to each user is to use PAM (Pluggable Authentication Module) modules, such as pam_mktemp and pam_namespace detailed in section 7.2.1.
why=Un /tmp commun à tous les utilisateurs permet des attaques par fichiers prévisibles (liens symboliques, course critique) et des fuites d'informations entre utilisateurs.
check=Recherche d'une ligne session utilisant pam_mktemp ou pam_namespace dans les fichiers PAM de connexion : common-session, system-login, system-auth, password-auth, login, sshd.
check=pam_namespace ne fait rien tant qu'aucun répertoire n'est déclaré : /etc/security/namespace.conf (ou namespace.d/*.conf) doit polyinstancier /tmp, /var/tmp ou $HOME/tmp. RHEL, Rocky et Alma chargent pam_namespace avec un fichier vide : NON CONFORME dans ce cas.
fix=Configurer pam_namespace (/etc/security/namespace.conf : « /tmp /tmp-inst/ level root,adm ») et ajouter « session required pam_namespace.so » ; ou PrivateTmp=yes pour les services systemd.
remark=Le PrivateTmp des services systemd et les répertoires $XDG_RUNTIME_DIR ne sont pas pris en compte : seule la séparation pour les sessions utilisateur est vérifiée.
en.why=A /tmp shared by all users allows attacks through predictable files (symbolic links, race conditions) and information leaks between users.
en.check=Looks for a session line using pam_mktemp or pam_namespace in the login PAM files: common-session, system-login, system-auth, password-auth, login, sshd.
en.check=pam_namespace does nothing until a directory is declared: /etc/security/namespace.conf (or namespace.d/*.conf) must polyinstantiate /tmp, /var/tmp or $HOME/tmp. RHEL, Rocky and Alma load pam_namespace with an empty file: NON-COMPLIANT in that case.
en.fix=Configure pam_namespace (/etc/security/namespace.conf: "/tmp /tmp-inst/ level root,adm") and add "session required pam_namespace.so"; or PrivateTmp=yes for systemd services.
en.remark=PrivateTmp for systemd services and the $XDG_RUNTIME_DIR directories are not taken into account: only separation for user sessions is checked.
@R56
title=Éviter l'usage d'exécutables avec les droits spéciaux setuid et setgid
section=6.4.3
section_title=Droits d’accès
chapter=6. Configuration système
guide=Seuls les logiciels de confiance issus, par exemple, de la distribution ou de dépôts officiels de paquets et spécifiquement conçus pour être utilisés avec les droits spéciaux setuid ou setgid peuvent avoir ces droits positionnés.
note.Information=La commande suivante permet de lister l’ensemble des fichiers avec les droits spéciaux setuid et setgid présents sur le système :
note.Information=| # find / -type f -perm /6000 -ls 2>/dev/null
note.Information=La commande suivante permet de retirer les droits spéciaux setuid ou setgid :
note.Information=| # chmod u-s <fichier>        # Retire le droit spécial setuid
note.Information=| # chmod g-s <fichier>        # Retire le droit spécial setgid
en.title=Avoiding using executables with setuid and setgid rights
en.section_title=Access rights
en.chapter=6. System configuration
en.guide=Only trusted software from, for example, distribution or official package repositories and specifically designed for use with setuid or setgid special permissions can have these permissions set.
en.note.Information=The following command lists all the files with the specific rights to the setuid and setgid present on the system:
en.note.Information=| # find / -type f -perm /6000 -ls 2>/dev/null
en.note.Information=The following command is used to remove the setuid or setgid special rights:
en.note.Information=| # chmod u-s <fichier>        # Remove the special setuid right
en.note.Information=| # chmod g-s <fichier>        # Remove the special setgid right
why=Un exécutable setuid ou setgid s'exécute avec les droits de son propriétaire : la moindre faille permet une élévation de privilèges. Seuls des programmes de confiance, issus de paquets officiels, doivent avoir ces droits.
check=Pendant le parcours de R53, les fichiers réguliers setuid ou setgid sont relevés. Pour chacun, le gestionnaire de paquets (dpkg -S, rpm -qf, pacman -Qqo, apk info -W) est interrogé : un fichier n'appartenant à aucun paquet est un écart.
check=Gestionnaire non supporté : « A VERIFIER ».
fix=Retirer le droit (« chmod u-s,g-s fichier ») ou installer le logiciel depuis un paquet officiel.
remark=Mêmes exclusions que R53. Le contrôle vérifie l'appartenance à un paquet, pas l'intégrité du fichier (voir R76).
en.why=A setuid or setgid executable runs with its owner's rights: the slightest flaw allows privilege escalation. Only trusted programs from official packages should have these rights.
en.check=During the R53 walk, setuid or setgid regular files are recorded. For each one the package manager (dpkg -S, rpm -qf, pacman -Qqo, apk info -W) is queried: a file belonging to no package is a deviation.
en.check=Unsupported package manager: "TO CHECK".
en.fix=Remove the right ("chmod u-s,g-s file") or install the software from an official package.
en.remark=Same exclusions as R53. The check verifies package ownership, not file integrity (see R76).
@R57
title=Éviter l'usage d'exécutables avec les droits spéciaux setuid root et setgid root
section=6.4.3
section_title=Droits d’accès
chapter=6. Configuration système
guide=Les exécutables avec les droits spéciaux setuid root et setgid root doivent être le moins nombreux possible. Lorsqu’il est attendu que seuls les administrateurs les exécutent, il faut leur retirer ces droits spéciaux (setuid ou setgid) et leur préférer les commandes comme su ou sudo, qui peuvent être surveillées.
note.Attention=Une vérification doit avoir lieu après chaque mise à jour car les droits spéciaux peuvent avoir été restaurés ou des exécutables supplémentaires peuvent aussi avoir été installés lors d’une mise à jour.
en.title=Avoiding using executables with setuid root and setgid root rights
en.section_title=Access rights
en.chapter=6. System configuration
en.guide=The executables with the setuid root and setgid root special rights should be as few as possible. When only administrators are expected to execute them, these special rights (setuid or setgid) should be removed and prefer commands like su or sudo, which can be monitored.
en.note.Attention=A check should take place after each update because special rights may have been restored or additional executables may also have been installed during an update.
why=Chaque exécutable setuid root est une élévation de privilèges potentielle. Ceux qui ne servent qu'aux administrateurs n'en ont pas besoin, puisque ceux-ci peuvent passer par sudo, qui est journalisé.
check=Pendant le parcours de R53, les exécutables setuid root (bit setuid, propriétaire root) et setgid root (bit setgid, groupe root) sont listés. Un setgid vers un autre groupe (shadow, _ssh…) ne donne pas les droits root et n'est pas retenu. Toujours « A VERIFIER » s'il y en a : le guide demande une revue, pas une suppression systématique.
fix=Retirer les droits des binaires inutiles pour les utilisateurs (« chmod u-s /usr/bin/chfn » etc.). Le guide demande de retirer ces droits aux exécutables que seuls les administrateurs utilisent, qui passeront alors par su ou sudo, et de refaire cette vérification après chaque mise à jour.
en.why=Every setuid root executable is a potential privilege escalation. Those used only by administrators do not need it, since administrators can use sudo, which is logged.
en.check=During the R53 walk, setuid root executables (setuid bit, owner root) and setgid root executables (setgid bit, group root) are listed. A setgid to another group (shadow, _ssh…) does not grant root privileges and is not counted. Always "TO CHECK" if there are any: the guide asks for a review, not systematic removal.
en.fix=Remove the rights from binaries users do not need ("chmod u-s /usr/bin/chfn" etc.). The guide asks to remove these rights from executables that only administrators use, who will then go through su or sudo, and to repeat this check after every update.
@R58
title=N'installer que les paquets strictement nécessaires
section=6.5
section_title=Gestion des paquets
chapter=6. Configuration système
guide=Le choix des paquets doit conduire à une installation aussi minimale que possible, se limitant à ne sélectionner que ceux qui sont nécessaires au besoin.
guide=Installation minimaliste Il est parfois plus facile d’obtenir une installation minimaliste en retirant tous les paquets présélectionnés, et de ne choisir que ceux nécessaires au contexte d’utilisation. Par exemple, la mise en œuvre d’un serveur ne requiert pas systématiquement l’installation d’une interface graphique locale (serveur X).
note.Attention=Certaines distributions fournissent des « rôles » préconfigurés. Il est déconseillé de baser son installation sur lesdits rôles étant donné que les choix des mainteneurs de la distribution ne correspondent pas forcément aux besoins propres, ce qui nécessitera l’installation de paquets supplémentaires.
en.title=Installing only strictly necessary packages
en.section_title=Package management
en.chapter=6. System configuration
en.guide=The choice of packages should lead to an installation as small as possible, limiting itself to select only what is required.
en.guide=Minimalist installation Sometimes it is easier to achieve a minimalist installation by removing all the preselected packages, and to choose only those necessary for the context of use. For example, the implementation of a server does not always require the installation of a local graphical interface (X server).
en.note.Attention=Some distributions provide pre-configured “roles”. It is not recommended to base an installation on these roles since the choices of the maintainers of the distribution do not match necessarily specific needs, which will require the installation of additional packages.
why=Chaque paquet installé est du code potentiellement vulnérable et à maintenir. Une installation minimale réduit la surface d'attaque et la charge de mise à jour.
check=Nombre de paquets installés (dpkg, rpm, pacman ou apk). Si un serveur graphique est présent (Xorg ou Xwayland) : NON CONFORME, car il est rarement justifié sur un serveur. Sinon « A VERIFIER » (justifier chaque paquet).
fix=Retirer les paquets inutiles (apt autoremove --purge, dnf autoremove, pacman -Rns $(pacman -Qdtq)). Partir d'une installation minimale.
remark=Sur un poste de travail, la présence d'un serveur graphique est normale : écart à exclure (-e R58).
en.why=Every installed package is potentially vulnerable code that must be maintained. A minimal installation reduces the attack surface and the update workload.
en.check=Number of installed packages (dpkg, rpm, pacman or apk). If a display server is present (Xorg or Xwayland): NON-COMPLIANT, since it is rarely justified on a server. Otherwise "TO CHECK" (justify each package).
en.fix=Remove unneeded packages (apt autoremove --purge, dnf autoremove, pacman -Rns $(pacman -Qdtq)). Start from a minimal installation.
en.remark=On a workstation a display server is normal: exclude the deviation (-e R58).
@R59
title=Utiliser des dépôts de paquets de confiance
section=6.5
section_title=Gestion des paquets
chapter=6. Configuration système
guide=Seuls les dépôts internes à l’organisation ou officiels (de la distribution ou de d’un éditeur) doivent être utilisés.
en.title=Using only official package repositories
en.section_title=Package management
en.chapter=6. System configuration
en.guide=Only repositories internal to the organisation, or official (from the distribution or from an editor) should be used.
why=Un dépôt non officiel, ou dont les signatures ne sont pas vérifiées, peut distribuer des paquets piégés : c'est une attaque directe de la chaîne d'approvisionnement.
check=Recherche de la désactivation de la vérification des signatures : apt (trusted=yes, allow-insecure, AllowUnauthenticated), yum/dnf/zypper (gpgcheck=0), pacman (SigLevel Never ou TrustAll). Avec dnf 4 ou yum, localpkg_gpgcheck doit aussi être activé dans dnf.conf, sinon les paquets installés depuis un fichier local ne sont pas vérifiés (option supprimée dans dnf5). Trouvée : NON CONFORME ; sinon « A VERIFIER » (l'origine des dépôts reste à valider).
fix=Rétablir la vérification des signatures et retirer les dépôts non officiels ou non internes. dnf 4 : « localpkg_gpgcheck=1 » dans la section [main] de /etc/dnf/dnf.conf.
remark=Les dépôts tiers signés (AUR via un assistant, PPA, COPR) ne sont pas détectés : leur légitimité est à valider manuellement.
en.why=An unofficial repository, or one whose signatures are not verified, can distribute trapped packages: a direct supply-chain attack.
en.check=Looks for disabled signature verification: apt (trusted=yes, allow-insecure, AllowUnauthenticated), yum/dnf/zypper (gpgcheck=0), pacman (SigLevel Never or TrustAll). With dnf 4 or yum, localpkg_gpgcheck must also be enabled in dnf.conf, otherwise packages installed from a local file are not verified (option removed in dnf5). Found: NON-COMPLIANT; otherwise "TO CHECK" (the origin of repositories remains to be validated).
en.fix=Restore signature verification and remove unofficial or non-internal repositories. dnf 4: "localpkg_gpgcheck=1" in the [main] section of /etc/dnf/dnf.conf.
en.remark=Signed third-party repositories (AUR through a helper, PPA, COPR) are not detected: their legitimacy must be validated manually.
@R60
title=Utiliser des dépôts de paquets durcis
section=6.5
section_title=Gestion des paquets
chapter=6. Configuration système
guide=Lorsque la distribution fournit plusieurs types de dépôts, la préférence doit aller à ceux contenant des paquets faisant l’objet de mesures de durcissement supplémentaires. Entre deux paquets fournissant le même service, ceux faisant l’objet de mesures de durcissement (à la compilation, à l’installation ou dans la configuration par défaut) doivent être privilégiés.
note.Attention=Dans certains cas, les paquets sont issus de serveurs appelés miroirs de dépôts et configurés dans le gestionnaire de paquets. Ces miroirs doivent être des copies conformes de dépôts officiels à jour.
en.title=Using hardened package repositories
en.section_title=Package management
en.chapter=6. System configuration
en.guide=When the distribution provides several types of repositories, preference should be given to those containing packages subject to additional hardening measures. Between two packages providing the same service, those subject to hardening (at compilation, installation, or default configuration) must be preferred.
en.note.Attention=In some cases, packages are sourced from servers called repository mirrors and configured in the package manager. These mirrors must be exact copies of official, upto-date repositories.
why=Certaines distributions proposent des paquets compilés avec plus de protections (PIE, RELRO, fortify, noyau durci) : à fonction égale, ils réduisent l'exploitabilité.
check=Non vérifiable automatiquement. Toujours « A VERIFIER ».
fix=Préférer les variantes durcies proposées par la distribution (ex. linux-hardened sur Arch, options de durcissement par défaut de Fedora et RHEL).
en.why=Some distributions offer packages built with more protections (PIE, RELRO, fortify, hardened kernel): for the same function, they reduce exploitability.
en.check=Cannot be checked automatically. Always "TO CHECK".
en.fix=Prefer the hardened variants offered by the distribution (e.g. linux-hardened on Arch, the default hardening options of Fedora and RHEL).
@R61
title=Effectuer des mises à jour régulières
section=6.6
section_title=Veille et maintenance
chapter=6. Configuration système
guide=Il est recommandé d’avoir une procédure de mise à jour de sécurité régulière et réactive.
en.title=Updating regularly the system
en.section_title=Monitoring and maintenance
en.chapter=6. System configuration
en.guide=It is recommended to have a regular and responsive security update procedure.
why=La majorité des compromissions exploitent des vulnérabilités connues et déjà corrigées. Appliquer rapidement les correctifs de sécurité est la mesure la plus efficace.
check=Recherche d'un mécanisme de mise à jour automatique : unattended-upgrades (APT::Periodic::Unattended-Upgrade), dnf-automatic, dnf5-automatic, yum-cron, packagekit-offline-update. Trouvé : CONFORME ; sinon « A VERIFIER » (une procédure manuelle peut exister).
fix=Debian/Ubuntu : « apt install unattended-upgrades ». RHEL/Fedora : « dnf install dnf-automatic », puis activer dnf-automatic-install.timer. Sinon, documenter une procédure régulière de mise à jour.
remark=Arch Linux ne propose pas de mise à jour automatique officielle : le résultat est « A VERIFIER », à justifier par une procédure.
en.why=Most compromises exploit known and already fixed vulnerabilities. Applying security fixes quickly is the most effective measure.
en.check=Looks for an automatic update mechanism: unattended-upgrades (APT::Periodic::Unattended-Upgrade), dnf-automatic, dnf5-automatic, yum-cron, packagekit-offline-update. Found: COMPLIANT; otherwise "TO CHECK" (a manual procedure may exist).
en.fix=Debian/Ubuntu: "apt install unattended-upgrades". RHEL/Fedora: "dnf install dnf-automatic", then enable dnf-automatic-install.timer. Otherwise, document a regular update procedure.
en.remark=Arch Linux has no official automatic update: the result is "TO CHECK", to be justified by a procedure.
@R62
title=Désactiver les services non nécessaires
section=7
section_title=Configuration des services
chapter=7. Configuration des services
guide=Seuls les composants strictement nécessaires au service rendu par le système doivent être installés. Tout service, et particulièrement ceux en écoute active sur le réseau, est un élément sensible. Seuls ceux connus et requis pour le fonctionnement et la maintenance doivent être installés. Il est recommandé de désinstaller les services dont la présence ne peut être justifiée ou de les désactiver si leur désinstallation n’est pas possible.
note.Information=Pour les distributions sous systemd, la commande suivante permet de lister l’ensemble des services installés sur le système :
note.Information=| # systemctl list-units --type service
note.Information=Les services couramment installés sur les distributions sont :
note.Information=• les services d’auto-configuration, tels DHCP 24 ou ZeroConf 25 , outre le fait qu’ils peuvent perturber le réseau sur lequel ils sont connectés, reçoivent des éléments dont la légitimité est difficile à assurer. Sauf besoin opérationnel, ceux-ci ne devraient pas s’exécuter sur un serveur ;
note.Information=• les services de RPC (portmap, rpc.statd, rpcbind…) ne sont en pratique utilisés que pour un serveur NFS ;
note.Information=• les services bureautiques comme dbus, hald, ConsoleKit, CUPS ou PolicyKit ne devraient pas s’exécuter sur un serveur ;
note.Information=• le service avahi, utilisé pour la publication et la découverte automatique de services sur le réseau. Sauf besoin opérationnel, celui-ci ne devrait pas s’exécuter sur un serveur ;
note.Information=• le serveur X, rarement utile sur un serveur.
en.title=Disabling the non-necessary services
en.section_title=Services configuration
en.chapter=7. Services configuration
en.guide=Only the components strictly necessary to the service provided by the system should be installed. Any service, especially in active listening on the network, is a sensitive element. Only those known and required for the operation and the maintenance must be installed. It is recommended to uninstall the services whose presence cannot be justified or to disable them if their uninstallation is not possible.
en.note.Information=For distributions under systemd, the following command lists all the services installed on the system:
en.note.Information=| # systemctl list-units --type service
en.note.Information=The services commonly installed on the distributions are:
en.note.Information=• autoconfiguration services, such as DHCP 24 or ZeroConf 25 , besides the fact that they can disrupt the network on which they are connected, these services can receive illegitimate data. Unless there is an operational need, they should not run on a server;
en.note.Information=• RPC services (portmap, rpc.statd, rpcbind…) are used in practice only for a NFS server;
en.note.Information=• office services such as dbus, hald, ConsoleKit, CUPS or PolicyKit should not be running on a server;
en.note.Information=• the avahi service, used for the publication and automatic discovery of services on the network. Unless there is an operational need, this service should not run on a server;
en.note.Information=• the X server, rarely useful on a server.
why=Tout service actif est du code exposé. Ceux qui ne servent pas, en particulier ceux qui écoutent sur le réseau (découverte mDNS, impression, Bluetooth, rpcbind), augmentent inutilement la surface d'attaque.
check=Recherche de services réputés inutiles sur un serveur, actifs selon systemd ou en tant que processus : avahi-daemon, cups, cups-browsed, serveur DHCP, bluetooth, rpcbind sans serveur NFS, serveur X. Un client DHCP actif est signalé à titre d'information, sans compter comme écart.
check=Trouvé : NON CONFORME ; sinon « A VERIFIER » (la liste complète des services reste à justifier).
fix=« systemctl disable --now service », ou mieux, désinstaller le paquet.
remark=La liste est indicative et pensée pour un serveur : sur un poste de travail, bluetooth ou cups sont souvent légitimes (exclusion possible avec -e R62).
en.why=Every active service is exposed code. Those that serve no purpose, especially those listening on the network (mDNS discovery, printing, Bluetooth, rpcbind), needlessly increase the attack surface.
en.check=Looks for services usually useless on a server, active according to systemd or as processes: avahi-daemon, cups, cups-browsed, DHCP server, bluetooth, rpcbind without an NFS server, X server. An active DHCP client is reported for information, without counting as a deviation.
en.check=Found: NON-COMPLIANT; otherwise "TO CHECK" (the full list of services remains to be justified).
en.fix="systemctl disable --now service", or better, uninstall the package.
en.remark=The list is indicative and designed for a server: on a workstation, bluetooth or cups are often legitimate (can be excluded with -e R62).
@R63
title=Désactiver les fonctionnalités des services non essentielles
section=7
section_title=Configuration des services
chapter=7. Configuration des services
guide=Les fonctionnalités configurées au niveau des services démarrés doivent être limitées au strict nécessaire.
note.Attention=La configuration par défaut des services suivants est souvent incomplète : SMTP (Exim, Postfix), NTP (ntpd) et DNS (Bind).
en.title=Disabling non-essential features of services
en.section_title=Services configuration
en.chapter=7. Services configuration
en.guide=The features configured at the level of launched services should be limited to the strict minimum.
en.note.Attention=The default configuration of the following services is often incomplete: SMTP (Exim, Postfix), NTP (ntpd) and DNS (Bind).
why=Même nécessaire, un service doit être limité aux fonctions utilisées : redirections SSH, listage de répertoires web, etc. Chaque fonction inutile est une possibilité de détournement.
check=Analyse de la configuration effective de sshd (sshd -T) : AllowTcpForwarding, X11Forwarding, AllowAgentForwarding et PermitTunnel ne doivent pas être actifs. Également : Options Indexes sous Apache, autoindex on sous nginx. Une fonction trouvée : NON CONFORME ; sinon « A VERIFIER ».
fix=Dans sshd_config : « AllowTcpForwarding no », « X11Forwarding no », « AllowAgentForwarding no », « PermitTunnel no ». Apache : « Options -Indexes ». nginx : « autoindex off ».
remark=Seuls sshd, Apache et nginx sont examinés.
en.why=Even when needed, a service must be limited to the features actually used: SSH forwarding, web directory listing, etc. Every unneeded feature is an opportunity for abuse.
en.check=Analyses the effective sshd configuration (sshd -T): AllowTcpForwarding, X11Forwarding, AllowAgentForwarding and PermitTunnel must not be enabled. Also: Options Indexes in Apache, autoindex on in nginx. One feature found: NON-COMPLIANT; otherwise "TO CHECK".
en.fix=In sshd_config: "AllowTcpForwarding no", "X11Forwarding no", "AllowAgentForwarding no", "PermitTunnel no". Apache: "Options -Indexes". nginx: "autoindex off".
en.remark=Only sshd, Apache and nginx are examined.
@R64
title=Configurer les privilèges des services
section=7
section_title=Configuration des services
chapter=7. Configuration des services
guide=Tous les services et exécutables disponibles sur le système doivent faire l’objet d’une analyse afin de connaître les privilèges qui leur sont associés, et doivent ensuite être mis en œuvre et configurés en vue d’en utiliser le strict nécessaire.
note.Information=Certains services ou exécutables nécessitent de posséder initialement ou tout le temps des privilèges pour démarrer ou pour fonctionner et d’accéder aux ressources du système.
en.title=Configuring the privileges of the services
en.section_title=Services configuration
en.chapter=7. Services configuration
en.guide=All services and executables available on the system must be analyzed in order to know the privileges associated with them, and must then be implemented and configured to use what is strictly necessary.
en.note.Information=Some services or executables require to own initially or all the time privileges to start or operate and to access the resources of the system.
why=Un service qui tourne avec plus de privilèges que nécessaire (root, capabilities étendues) donne davantage à un attaquant qui le compromet.
check=Recensement des exécutables dotés de capabilities (getcap -r sur /usr/bin, /usr/sbin, /usr/lib…) et des processus en écoute réseau. Toujours « A VERIFIER » : l'analyse des privilèges nécessaires est propre à chaque service.
fix=Faire tourner chaque service sous un compte dédié, avec CapabilityBoundingSet=, NoNewPrivileges=yes et sans setuid. Retirer les capabilities inutiles (setcap -r).
en.why=A service running with more privileges than needed (root, extended capabilities) gives more to an attacker who compromises it.
en.check=Lists executables with capabilities (getcap -r on /usr/bin, /usr/sbin, /usr/lib…) and processes listening on the network. Always "TO CHECK": analysing the privileges needed is specific to each service.
en.fix=Run each service under a dedicated account, with CapabilityBoundingSet=, NoNewPrivileges=yes and no setuid. Remove unneeded capabilities (setcap -r).
@R65
title=Cloisonner les services
section=7.1
section_title=Cloisonnement
chapter=7. Configuration des services
guide=Dans le cadre du principe de minimisation, il est recommandé de cloisonner les services avec les mécanismes de confinement, de filtrage et d’isolation disponibles dans le noyau Linux.
en.title=Partitioning the services
en.section_title=Partitioning
en.chapter=7. Services configuration
en.guide=As part of the principle of minimization, it is recommended to partition the services with the containment, filtering and isolation mechanisms available in the Linux kernel.
why=Cloisonner un service (espaces de noms, seccomp, systèmes de fichiers en lecture seule, cgroups) limite ce qu'il peut atteindre s'il est compromis.
check=« systemd-analyze security » note l'exposition de chaque service. Au moins un service noté UNSAFE : NON CONFORME ; seulement des EXPOSED : PARTIEL ; tous en dessous : CONFORME. Sans systemd : « A VERIFIER ».
fix=Ajouter aux unités (systemctl edit service) : ProtectSystem=strict, ProtectHome=yes, PrivateTmp=yes, NoNewPrivileges=yes, SystemCallFilter=@system-service, RestrictAddressFamilies=…, puis relancer systemd-analyze security service.
remark=Contrôle long (ignoré avec -f). Le score de systemd-analyze est indicatif : beaucoup d'unités de la distribution sont UNSAFE par défaut, ce qui rend la conformité difficile.
en.why=Sandboxing a service (namespaces, seccomp, read-only file systems, cgroups) limits what it can reach if compromised.
en.check="systemd-analyze security" rates the exposure of each service. At least one service rated UNSAFE: NON-COMPLIANT; only EXPOSED: PARTIAL; all below: COMPLIANT. Without systemd: "TO CHECK".
en.fix=Add to the units (systemctl edit service): ProtectSystem=strict, ProtectHome=yes, PrivateTmp=yes, NoNewPrivileges=yes, SystemCallFilter=@system-service, RestrictAddressFamilies=…, then rerun systemd-analyze security service.
en.remark=Long check (skipped with -f). The systemd-analyze score is indicative: many distribution units are UNSAFE by default, which makes compliance difficult.
@R66
title=Durcir les composants de cloisonnement
section=7.1
section_title=Cloisonnement
chapter=7. Configuration des services
guide=Tout composant support de cloisonnement doit être durci, notamment par l’application de mesures techniques contrant les tentatives d’exploitation.
en.title=Hardening the partitioning components
en.section_title=Partitioning
en.chapter=7. Services configuration
en.guide=Each component supporting the virtualization must be hardened, especially by applying technical measures to counter the exploit attempts.
why=Les composants qui assurent le cloisonnement (moteurs de conteneurs, hyperviseurs) sont des cibles de choix : une évasion donne accès à l'hôte et à tous les autres environnements.
check=Détection des moteurs installés (dockerd, containerd, podman, lxc, libvirtd, qemu, crun, runc) : présents → « A VERIFIER » (leur durcissement est à examiner) ; absents → N/A.
fix=Docker en mode rootless ou userns-remap, profils seccomp et AppArmor/SELinux actifs, pas de conteneurs --privileged ; libvirt avec sVirt ; mises à jour rapides de ces composants.
en.why=The components that provide isolation (container engines, hypervisors) are prime targets: an escape gives access to the host and to every other environment.
en.check=Detects installed engines (dockerd, containerd, podman, lxc, libvirtd, qemu, crun, runc): present → "TO CHECK" (their hardening must be examined); absent → N/A.
en.fix=Docker in rootless mode or with userns-remap, active seccomp and AppArmor/SELinux profiles, no --privileged containers; libvirt with sVirt; prompt updates of these components.
@R67
title=Sécuriser les authentifications distante par PAM
section=7.2.1
section_title=Pluggable Authentication Module ou module d’authentification enfichable
chapter=7. Configuration des services
guide=Quand l’authentification se déroule au travers d’une application distante (réseau), le protocole d’authentification utilisé par PAM doit être sécurisé (chiffrement du flux, authentification du serveur distant, mécanismes d’anti-rejeu…).
note.Information=Certains protocoles comme Kerberos proposent des fonctions de communication sécurisée, par exemple le module pam_krb5 si le keytab host est renseigné pour le système. D’autres modules, tels pam_ldap ou pam_mysql, ne chercheront pas à établir de communication sécurisée entre le client PAM et l’application s’ils ne sont pas configurés explicitement en ce sens.
en.title=Secure remote authentication with PAM
en.section_title=Pluggable Authentication Module
en.chapter=7. Services configuration
en.guide=When authentication takes place through a remote application (network), the authentication protocol used by PAM must be secure (flow encryption, remote server authentication, anti-replay mechanisms,…).
en.note.Information=Some protocols like Kerberos offer secure communication functions, for example the pam_krb5 module if the keytab host is specified for the system. Other modules, such as pam_ldap or pam_mysql, will not attempt to establish a secure communication between the PAM client and the application if they are not explicitly configured to do so.
why=Une authentification PAM déléguée à un serveur distant (LDAP, Kerberos, RADIUS…) doit chiffrer le flux et authentifier le serveur : sinon les mots de passe circulent en clair, ou un faux serveur peut valider n'importe quelle connexion.
check=Recherche dans PAM des modules d'authentification distante (pam_ldap, pam_sss, pam_krb5, pam_radius, pam_mysql, pam_winbind, pam_pgsql). Aucun : N/A.
check=Pour LDAP et SSSD : l'URI ldap:// sans StartTLS et la non-vérification du certificat serveur (tls_reqcert never/allow, tls_checkpeer no) sont des écarts. RADIUS et bases SQL : « A VERIFIER ».
fix=Utiliser ldaps:// ou StartTLS (ldap_id_use_start_tls = true), avec ldap_tls_reqcert = demand et une autorité de certification configurée.
en.why=PAM authentication delegated to a remote server (LDAP, Kerberos, RADIUS…) must encrypt the traffic and authenticate the server: otherwise passwords travel in clear text, or a rogue server can accept any login.
en.check=Looks in PAM for remote authentication modules (pam_ldap, pam_sss, pam_krb5, pam_radius, pam_mysql, pam_winbind, pam_pgsql). None: N/A.
en.check=For LDAP and SSSD: an ldap:// URI without StartTLS and no server certificate verification (tls_reqcert never/allow, tls_checkpeer no) are deviations. RADIUS and SQL databases: "TO CHECK".
en.fix=Use ldaps:// or StartTLS (ldap_id_use_start_tls = true), with ldap_tls_reqcert = demand and a configured certificate authority.
@R68
title=Protéger les mots de passe stockés
section=7.2.1
section_title=Pluggable Authentication Module ou module d’authentification enfichable
chapter=7. Configuration des services
guide=Tout mot de passe doit être protégé par des mécanismes cryptographiques évitant de les exposer en clair à un attaquant. Pour cela, se référer à la section 4.6 Stockage de mots de passe du guide Recommandations relatives à l’authentification multifacteur et aux mots de passe [9].
note.Information=PAM peut être configuré afin d’utiliser yescrypt en ajoutant dans le fichier /etc/pam.d/common-password la directive suivante : password required pam_unix.so obscure yescrypt rounds =11
note.Information=Si le système est ancien et ne supporte pas yescrypt, il est recommandé d’utiliser SHA-512crypt en augmentant le nombre de tours : password required pam_unix.so obscure sha512 rounds =65536
note.Information=Pour plus d’information, se référer à man 5 crypt.
en.title=Protecting the stored passwords
en.section_title=Pluggable Authentication Module
en.chapter=7. Services configuration
en.guide=Any password must be protected by cryptographic mechanisms to avoid exposing them to an attacker. To do so, see the section 4.6 Stockage de mots de passe of the guide Recommandations relatives à l’authentification multifacteur et aux mots de passe [9].
en.note.Information=PAM can be configured to use yescrypt by adding in the file /etc/pam.d/common-password the following directive: password required pam_unix.so obscure yescrypt rounds =11
en.note.Information=If the system is outdated and does not support yescrypt, it is recommended to use SHA-512crypt and increase the number of rounds: password required pam_unix.so obscure sha512 rounds =65536
en.note.Information=For more information, refer to man crypt(5).
why=Les mots de passe doivent être stockés sous forme d'empreintes résistantes au cassage (yescrypt, SHA-512 crypt, bcrypt). MD5 ou DES se cassent en quelques minutes ; une empreinte dans /etc/passwd est lisible par tous.
check=Lecture de /etc/shadow : chaque mot de passe actif doit utiliser yescrypt ($y$, $gy$, $7$), SHA-512 ($6$) ou bcrypt ($2a/b/y$). Aucune empreinte ne doit figurer dans /etc/passwd. ENCRYPT_METHOD de /etc/login.defs doit être YESCRYPT ou SHA512.
fix=ENCRYPT_METHOD YESCRYPT (ou SHA512) dans /etc/login.defs, puis faire changer les mots de passe concernés (« passwd -e compte »).
remark=SHA-256 crypt ($5$) est compté comme faible. Nécessite root (lecture de /etc/shadow).
en.why=Passwords must be stored as crack-resistant hashes (yescrypt, SHA-512 crypt, bcrypt). MD5 or DES are cracked in minutes; a hash in /etc/passwd is readable by everyone.
en.check=Reads /etc/shadow: every active password must use yescrypt ($y$, $gy$, $7$), SHA-512 ($6$) or bcrypt ($2a/b/y$). No hash may appear in /etc/passwd. ENCRYPT_METHOD in /etc/login.defs must be YESCRYPT or SHA512.
en.fix=ENCRYPT_METHOD YESCRYPT (or SHA512) in /etc/login.defs, then have the affected passwords changed ("passwd -e account").
en.remark=SHA-256 crypt ($5$) counts as weak. Requires root (reading /etc/shadow).
@R69
title=Sécuriser les accès aux bases utilisateur distantes
section=7.2.2
section_title=Name Service Switch ou service de gestion de noms
chapter=7. Configuration des services
guide=Lorsque les bases utilisateur sont stockées sur un serveur réseau distant, NSS doit être configuré pour établir une liaison sécurisée permettant au minimum d’authentifier le serveur et de protéger le canal de communication.
en.title=Securing access to remote user databases
en.section_title=Name Service Switch
en.chapter=7. Services configuration
en.guide=When the user databases are stored on a remote network service, NSS must be configured to establish a secure link that allows, at minimum, to authenticate the server and protect the communication channel.
why=Si NSS interroge un annuaire distant en clair, un attaquant sur le réseau peut lire ou falsifier les comptes et les groupes (ajouter un utilisateur au groupe wheel, par exemple).
check=Analyse de /etc/nsswitch.conf (passwd, group, shadow) :
check=• NIS : NON CONFORME (aucune protection) ;
check=• ldap ou sss : vérification TLS comme pour R67 ;
check=• winbind ou compat : « A VERIFIER » ;
check=• uniquement local : N/A. « sss » est ignoré si SSSD n'est pas configuré (ni sssd.conf ni conf.d/*.conf) : authselect l'ajoute par défaut sur RHEL, Rocky et Alma.
fix=Utiliser SSSD avec ldaps:// ou StartTLS et la vérification du certificat. Abandonner NIS.
en.why=If NSS queries a remote directory in clear text, an attacker on the network can read or forge accounts and groups (adding a user to the wheel group, for example).
en.check=Analyses /etc/nsswitch.conf (passwd, group, shadow):
en.check=• NIS: NON-COMPLIANT (no protection);
en.check=• ldap or sss: TLS check as for R67;
en.check=• winbind or compat: "TO CHECK";
en.check=• local only: N/A. "sss" is ignored when SSSD is not configured (no sssd.conf nor conf.d/*.conf): authselect adds it by default on RHEL, Rocky and Alma.
en.fix=Use SSSD with ldaps:// or StartTLS and certificate verification. Drop NIS.
@R70
title=Séparer les comptes système et d'administrateur de l'annuaire
section=7.2.2
section_title=Name Service Switch ou service de gestion de noms
chapter=7. Configuration des services
guide=Il est recommandé de ne pas avoir de recouvrement de compte entre ceux utilisés par le système d’exploitation et ceux utilisés pour administrer l’annuaire. L’usage de comptes administrateur d’annuaire pour effectuer des requêtes d’énumération de comptes par NSS doit être prohibé.
en.title=Separating the system accounts and directory administrator
en.section_title=Name Service Switch
en.chapter=7. Services configuration
en.guide=It is recommended not to have overlapping accounts between those used by the operating system and those used to administer the directory. Using directory administrator accounts to perform enumeration queries accounts by NSS must be prohibited.
why=Un compte administrateur de l'annuaire utilisé par NSS ou PAM sur chaque machine expose ses identifiants partout : la compromission d'un seul serveur donne le contrôle de l'annuaire.
check=Recherche du compte de liaison (binddn, rootbinddn, ldap_default_bind_dn) dans les configurations nslcd, ldap, pam_ldap et sssd. Un DN de type cn=admin, administrator, manager, root ou directory manager : NON CONFORME. Pas d'annuaire : N/A.
fix=Créer un compte de consultation dédié, en lecture seule, utilisé seulement pour les énumérations NSS.
en.why=A directory administrator account used by NSS or PAM on every machine exposes its credentials everywhere: compromising a single server gives control of the directory.
en.check=Looks for the bind account (binddn, rootbinddn, ldap_default_bind_dn) in the nslcd, ldap, pam_ldap and sssd configurations. A DN such as cn=admin, administrator, manager, root or directory manager: NON-COMPLIANT. No directory: N/A.
en.fix=Create a dedicated read-only lookup account, used only for NSS enumerations.
@R71
title=Mettre en place un système de journalisation
section=7.2.3
section_title=Journalisation
chapter=7. Configuration des services
guide=Il est conseillé d’appliquer les recommandations de la note technique « Recommandations de sécurité pour l’architecture d’un système de journalisation » [7].
en.title=Implementing a logging system
en.section_title=Logging
en.chapter=7. Services configuration
en.guide=It is recommended to apply the recommendations of the technical note “Recommandations de sécurité pour l’architecture d’un système de journalisation” [7].
why=Sans journalisation, impossible de détecter une attaque ou d'en reconstituer le déroulé. Centraliser les journaux sur un serveur distant les protège contre l'effacement par un attaquant qui a pris la main sur la machine.
check=Recherche d'un service de journalisation actif : rsyslog, syslog-ng, syslogd, systemd-journald. Aucun : NON CONFORME.
check=Un export distant est recherché : rsyslog (@, @@, omfwd, omrelp), syslog-ng (destination réseau), systemd-journal-upload. Journalisation locale seulement : PARTIEL.
fix=Configurer l'envoi vers un collecteur central (rsyslog « *.* @@collecteur:6514 » avec TLS, ou systemd-journal-upload) et appliquer la note ANSSI sur l'architecture d'un système de journalisation.
en.why=Without logging, an attack cannot be detected or reconstructed. Centralising logs on a remote server protects them from being erased by an attacker who has taken over the machine.
en.check=Looks for an active logging service: rsyslog, syslog-ng, syslogd, systemd-journald. None: NON-COMPLIANT.
en.check=A remote export is looked for: rsyslog (@, @@, omfwd, omrelp), syslog-ng (network destination), systemd-journal-upload. Local logging only: PARTIAL.
en.fix=Configure forwarding to a central collector (rsyslog "*.* @@collector:6514" with TLS, or systemd-journal-upload) and apply the ANSSI note on the architecture of a logging system.
@R72
title=Mettre en place des journaux d'activité de service dédiés
section=7.2.3
section_title=Journalisation
chapter=7. Configuration des services
guide=Chaque service doit posséder un journal d’événements dédié sur le système. Ce journal ne doit être accessible que par le serveur syslog, et ne doit pas être lisible, modifiable ou supprimable par le service directement.
note.Information=L’usage de la fonction syslog() de la glibc est une solution envisageable. L’envoi des évènements peut être aussi réalisé par la commande shell logger 39 .
en.title=Implementing dedicated service activity journals
en.section_title=Logging
en.chapter=7. Services configuration
en.guide=Each service must have a dedicated event logging journal on the system. This log must only be accessible by the syslog server, and must not be readable, editable or deletable by the service directly.
en.note.Information=The use of the function syslog() from the glibc is a possible solution. Sending messages can also be done through the logger 39 command.
why=Un journal par service facilite l'analyse. S'il est lisible ou modifiable par d'autres que le système de journalisation, un attaquant peut y lire des secrets ou effacer ses traces.
check=Recherche dans /var/log de fichiers lisibles ou modifiables par tous (hors wtmp, lastlog, utmp). Trouvés : NON CONFORME ; sinon « A VERIFIER » (séparation par service et droits du service à valider).
fix=« chmod o-rwx » sur les journaux concernés ; configurer rsyslog ou logrotate pour créer les fichiers en 640 (« create 0640 root adm »).
en.why=One log per service makes analysis easier. If it can be read or modified by anyone other than the logging system, an attacker can read secrets in it or erase their tracks.
en.check=Looks in /var/log for world-readable or world-writable files (except wtmp, lastlog, utmp). Found: NON-COMPLIANT; otherwise "TO CHECK" (separation per service and service rights to be validated).
en.fix="chmod o-rwx" on the affected logs; configure rsyslog or logrotate to create files as 640 ("create 0640 root adm").
@R73
title=Journaliser l'activité système avec auditd
section=7.2.3
section_title=Journalisation
chapter=7. Configuration des services
guide=La journalisation de l’activité du système doit être faite au travers du service auditd.
guide=Exemple de configuration auditd Le fichier de configuration /etc/audit/audit.rules de auditd suivant enregistre les actions présentant un intérêt :
guide=| # Exécution de insmod, rmmod et modprobe
guide=| -w /sbin/insmod   -p x
guide=| -w /sbin/modprobe -p x
guide=| -w /sbin/rmmod    -p x
guide=| # Sur les distributions GNU/Linux récentes, insmod, rmmod et modprobe sont
guide=| # des liens symboliques de kmod
guide=| -w /bin/kmod      -p x
guide=| # Journaliser les modifications dans /etc/
guide=| -w /etc/ -p wa
guide=| # Surveillance de montage/démontage
guide=| -a exit,always -S mount -S umount2
guide=| # Appels de syscalls x86 suspects
guide=| -a exit,always -S ioperm -S modify_ldt
guide=| # Appels de syscalls qui doivent être rares et surveillés de près
guide=| -a exit,always -S get_kernel_syms -S ptrace
guide=| -a exit,always -S prctl
guide=| # Rajout du monitoring pour la création ou suppression de fichiers
guide=| # Ces règles peuvent avoir des conséquences importantes sur les
guide=| # performances du système
guide=| -a exit,always -F arch=b64 -S unlink -S rmdir -S rename
guide=| -a exit,always -F arch=b64 -S creat -S open -S openat -F exit=-EACCES
guide=| -a exit,always -F arch=b64 -S truncate -S ftruncate -F exit=-EACCES
guide=| # Rajout du monitoring pour le chargement, le changement et
guide=| # le déchargement de module noyau
guide=| -a exit,always -F arch=b64 -S init_module -S delete_module
guide=| -a exit,always -F arch=b64 -S finit_module
guide=| # Verrouillage de la configuration de auditd
guide=-e 2
note.Information=Les journaux ainsi créés par auditd peuvent être verbeux en particulier quand de nombreuses activités sont rapportées. L’outil aureport permet de sélectionner les informations intéressantes en fonction de critères bien spécifiques :
note.Information=• contexte sur des échecs d’authentification,
note.Information=• rapport d’évènement sur certains fichiers ou répertoires,
note.Information=• évènements anormaux (crash de logiciels, reconfiguration de cartes réseau…),
note.Information=• …
en.title=Logging the system activity with auditd
en.section_title=Logging
en.chapter=7. Services configuration
en.guide=The logging of the system activity must be done through the auditd service.
en.guide=Example of auditd configuration The following auditd configuration file /etc/audit/audit.rules records actions that can be of interest:
en.guide=| # Run of insmod, rmmod and modprobe
en.guide=| -w /sbin/insmod    -p x
en.guide=| -w /sbin/modprobe -p x
en.guide=| -w /sbin/rmmod     -p x
en.guide=| # On recent GNU / Linux distributions, insmod, rmmod and
en.guide=| # modprobe are symbolic links of kmod
en.guide=| -w /bin/kmod       -p x
en.guide=| # Log changes in /etc/
en.guide=| -w /etc/ -p wa
en.guide=| # Mounting / unmounting monitoring
en.guide=| -a exit,always -S mount -S umount2
en.guide=| # Suspicious x86 syscalls calls
en.guide=| -a exit,always -S ioperm -S modify_ldt
en.guide=| # Syscalls calls that must be rare and closely monitored
en.guide=| -a exit,always -S get_kernel_syms -S ptrace
en.guide=| -a exit,always -S prctl
en.guide=| # Added monitoring for creating or deleting files
en.guide=| # These rules can have important consequences on the
en.guide=| # system performance
en.guide=| -a exit,always -F arch=b64 -S unlink -S rmdir -S rename
en.guide=| -a exit,always -F arch=b64 -S creat -S open -S openat -F exit=-EACCES
en.guide=| -a exit,always -F arch=b64 -S truncate -S ftruncate -F exit=-EACCES
en.guide=| # Added monitoring for loading, changing and unloading kernel modules
en.guide=| -a exit,always -F arch=b64 -S init_module -S delete_module
en.guide=| -a exit,always -F arch=b64 -S finit_module
en.guide=| # Locking the auditd configuration
en.guide=-e 2
en.note.Information=The logs thus created by auditd can be verbose especially when many activities are reported. The aureport tool allows you to select interesting information depending on very specific criteria:
en.note.Information=• context on authentication failures;
en.note.Information=• event report on specific files or directories;
en.note.Information=• abnormal events (software crashes, reconfiguration of network cards…);
en.note.Information=• …
why=auditd journalise au niveau du noyau des évènements de sécurité que syslog ne voit pas : chargement de modules, modifications de /etc, montages, appels système sensibles (ptrace, execve).
check=auditd doit être actif. Ses règles (auditctl -l, ou à défaut les fichiers de règles) doivent couvrir le chargement de modules (insmod, modprobe, kmod, init_module), les modifications de /etc (-w /etc/ -p wa), mount/umount et ptrace. La configuration doit être verrouillée (-e 2, « enabled 2 »). PARTIEL si une partie seulement est présente.
fix=« systemctl enable --now auditd », puis reprendre les règles de l'exemple du guide dans /etc/audit/rules.d/anssi.rules, terminées par « -e 2 », et appliquer avec augenrules --load.
remark=« -e 2 » rend les règles immuables jusqu'au redémarrage. La recherche de mots-clés est approximative : une règle présente sous une autre forme peut ne pas être reconnue.
en.why=auditd logs, at kernel level, security events syslog does not see: module loading, changes to /etc, mounts, sensitive system calls (ptrace, execve).
en.check=auditd must be running. Its rules (auditctl -l, or failing that the rule files) must cover module loading (insmod, modprobe, kmod, init_module), changes to /etc (-w /etc/ -p wa), mount/umount and ptrace. The configuration must be locked (-e 2, "enabled 2"). PARTIAL if only part is present.
en.fix="systemctl enable --now auditd", then copy the rules of the guide's example into /etc/audit/rules.d/anssi.rules, ending with "-e 2", and apply with augenrules --load.
en.remark="-e 2" makes the rules immutable until reboot. The keyword search is approximate: a rule written in another form may not be recognised.
@R74
title=Durcir le service de messagerie locale
section=7.2.4
section_title=Messagerie
chapter=7. Configuration des services
guide=Quand un service de messagerie est installé sur la machine, il doit être configuré pour n’accepter que :
guide=• les messages à destination d’un compte utilisateur local à la machine ;
guide=• les connexions sur l’interface réseau de la boucle locale, les connexions distantes au service de messagerie doivent être rejetées.
en.title=Hardening the local messaging service
en.section_title=Messaging
en.chapter=7. Services configuration
en.guide=When a mail service is installed on the machine, it must be configured so that it accepts only:
en.guide=• mails to a local user of the machine;
en.guide=• connections through the local loop network interface (remote connections to the mail service must be rejected).
why=Un serveur de messagerie local qui accepte des connexions extérieures ou relaie vers d'autres domaines peut être utilisé pour envoyer du spam ou attaquer le réseau.
check=Recherche de ports SMTP (25, 465, 587) en écoute hors de la boucle locale (ss -tulnp) : présents → NON CONFORME. MTA présent en local uniquement : CONFORME. Aucun MTA : N/A.
fix=Postfix : « inet_interfaces = loopback-only » et « mydestination = $myhostname, localhost ». Exim : « dc_local_interfaces='127.0.0.1 ; ::1' ».
remark=Le contrôle vérifie l'écoute réseau, pas la restriction aux seuls destinataires locaux.
en.why=A local mail server that accepts outside connections or relays to other domains can be used to send spam or attack the network.
en.check=Looks for SMTP ports (25, 465, 587) listening outside the loopback (ss -tulnp): present → NON-COMPLIANT. MTA listening locally only: COMPLIANT. No MTA: N/A.
en.fix=Postfix: "inet_interfaces = loopback-only" and "mydestination = $myhostname, localhost". Exim: "dc_local_interfaces='127.0.0.1 ; ::1'".
en.remark=The check verifies network listening, not the restriction to local recipients only.
@R75
title=Configurer un alias de messagerie des comptes de service
section=7.2.4
section_title=Messagerie
chapter=7. Configuration des services
guide=Pour chaque service exploité sur le système, ainsi que pour le compte d’administrateur (ou root), un alias vers un compte utilisateur administrateur doit être configuré afin que celui-ci reçoive les notifications et les rapports adressés par messagerie électronique.
en.title=Configuring aliases for service accounts
en.section_title=Messaging
en.chapter=7. Services configuration
en.guide=For each service running on the machine, as well as the root account, an email alias to an administrator user must be configured to receive notifications and reports sent via email.
why=Les services et cron envoient leurs alertes par courriel à root ou à leur compte. Sans alias, ces messages restent dans une boîte locale que personne ne lit.
check=Si un MTA est présent, /etc/aliases (ou /etc/mail/aliases) doit contenir un alias pour root. Sans MTA : N/A.
fix=« root: admin@exemple.fr » dans /etc/aliases, puis « newaliases ». Ajouter aussi un alias pour chaque compte de service.
remark=Seul l'alias de root est vérifié, pas ceux de chaque service.
en.why=Services and cron send their alerts by email to root or to their own account. Without an alias, these messages stay in a local mailbox nobody reads.
en.check=If an MTA is present, /etc/aliases (or /etc/mail/aliases) must contain an alias for root. No MTA: N/A.
en.fix="root: admin@example.com" in /etc/aliases, then "newaliases". Also add an alias for each service account.
en.remark=Only root's alias is checked, not those of each service.
@R76
title=Sceller et vérifier l'intégrité des fichiers
section=7.2.5
section_title=Surveillance du système de fichiers
chapter=7. Configuration des services
guide=Tout fichier qui ne revêt pas un caractère transitoire (comme des fichiers temporaires, des bases de données…) doit être surveillé par un logiciel de scellement. Cela inclut notamment : les répertoires contenant des exécutables, des bibliothèques, des fichiers de configuration, ainsi que tout fichier pouvant contenir des éléments sensibles (clés cryptographiques, mots de passe, données confidentielles…).
en.title=Sealing and checking files integrity
en.section_title=File System monitoring
en.chapter=7. Services configuration
en.guide=Any file that is not transient (such as temporary files, databases, …) must be monitored by a sealing software. This includes among others: directories containing executables, libraries, configuration files, as well as any files that may contain sensitive elements (cryptographic keys, passwords, confidential data…).
why=Un outil de scellement (AIDE, Tripwire) mémorise l'empreinte des fichiers système et détecte toute modification : binaire remplacé, configuration altérée, porte dérobée.
check=Recherche d'un outil installé : aide, tripwire, samhain, ossec, wazuh. Aucun : NON CONFORME. Pour AIDE, la base doit être initialisée (/var/lib/aide/aide.db*) et une vérification périodique planifiée (cron ou timer systemd) ; PARTIEL sinon.
fix=« aide --init », puis « mv aide.db.new aide.db », puis activer une vérification quotidienne (aidecheck.timer ou cron), avec envoi des rapports à un administrateur.
en.why=A sealing tool (AIDE, Tripwire) records the fingerprint of system files and detects any change: replaced binary, altered configuration, backdoor.
en.check=Looks for an installed tool: aide, tripwire, samhain, ossec, wazuh. None: NON-COMPLIANT. For AIDE, the database must be initialised (/var/lib/aide/aide.db*) and a periodic check scheduled (cron or systemd timer); PARTIAL otherwise.
en.fix="aide --init", then "mv aide.db.new aide.db", then enable a daily check (aidecheck.timer or cron), with reports sent to an administrator.
@R77
title=Protéger la base de données des scellés
section=7.2.5
section_title=Surveillance du système de fichiers
chapter=7. Configuration des services
guide=La base de données de scellement doit être protégée de tout accès frauduleux par des mécanismes de signature cryptographique (avec la clé utilisée pour la signature non enregistrée localement en clair), ou être éventuellement stockée sur une machine distincte de celle sur laquelle le scellement est réalisé.
en.title=Protecting the sealing database
en.section_title=File System monitoring
en.chapter=7. Services configuration
en.guide=The sealing database must be protected from malicious access by cryptographic signature mechanisms (with the key used for the signature not locally stored in plaintext), or possibly stored on a separate machine of the one on which the sealing is done.
why=Si la base des empreintes est stockée sur la machine sans protection, un attaquant qui modifie des fichiers peut aussi mettre la base à jour et rester invisible.
check=Aucun outil de scellement : NON CONFORME. Sinon « A VERIFIER » : la signature de la base ou son stockage hors de la machine ne se vérifient pas automatiquement.
fix=Signer la base (clé conservée hors de la machine) ou la copier après chaque mise à jour sur un support en lecture seule, ou un serveur distinct, et vérifier depuis cette copie.
en.why=If the fingerprint database is stored on the machine without protection, an attacker who modifies files can also update the database and stay invisible.
en.check=No sealing tool: NON-COMPLIANT. Otherwise "TO CHECK": signing the database or storing it off the machine cannot be verified automatically.
en.fix=Sign the database (key kept off the machine) or copy it after each update to read-only media or a separate server, and check from that copy.
@R78
title=Cloisonner les services réseau
section=7.3
section_title=Services réseau
chapter=7. Configuration des services
guide=Les services 42 réseau doivent autant que possible être hébergés sur des environnements 43 distincts. Cela évite d’avoir d’autres services potentiellement affectés si l’un d’eux se retrouve compromis sous le même environnement.
en.title=Partitioning the network services
en.section_title=Network services
en.chapter=7. Services configuration
en.guide=Network services 42 should as much as possible be hosted on isolated environments 43 . This avoids having other potentially affected services if one of them gets compromised under the same environment.
why=Si plusieurs services réseau partagent un même environnement, la compromission de l'un expose tous les autres (fichiers, mémoire, identifiants).
check=Comptage des processus distincts en écoute hors boucle locale. Toujours « A VERIFIER » : la séparation en environnements distincts (machines virtuelles, conteneurs, systèmes dédiés) relève de l'architecture.
fix=Héberger chaque service exposé dans un environnement dédié : machine virtuelle, conteneur durci, ou au minimum une unité systemd fortement cloisonnée (R65).
en.why=If several network services share one environment, compromising one exposes all the others (files, memory, credentials).
en.check=Counts the distinct processes listening outside the loopback. Always "TO CHECK": separation into distinct environments (virtual machines, containers, dedicated systems) is a matter of architecture.
en.fix=Host each exposed service in a dedicated environment: virtual machine, hardened container, or at least a strongly sandboxed systemd unit (R65).
@R79
title=Durcir et surveiller les services exposés
section=7.3
section_title=Services réseau
chapter=7. Configuration des services
guide=Les services exposés à des flux non maîtrisés doivent être durcis et particulièrement surveillés.
guide=Cette surveillance consiste à caractériser le comportement du service, et à reporter tout écart par rapport à son fonctionnement nominal déduit des spécifications initiales attendues.
note.Exemple=Un service Web reposant sur une authentification HTTP basique peut être exploitable à plusieurs niveaux : 1. matériel (micrologiciel 44 , pilote logiciel de cartes réseau…) ;
note.Exemple=2. réseau (Ethernet, IP, TCP) ;
note.Exemple=3. applicatif (couche SSL/TLS, en-têtes HTTP émis et reçus avant l’authentification).
en.title=Hardening and monitoring the exposed services
en.section_title=Network services
en.chapter=7. Services configuration
en.guide=Services exposed to uncontrolled flows must be hardened and particularly monitored. Monitoring consists of characterizing the behavior of the service, and reporting any deviation from its nominal operation deduced from the initial expected specifications.
en.note.Exemple=A Web service based on basic HTTP authentication may be exploitable on different levels: 1. hardware (firmware, network card drivers…);
en.note.Exemple=2. network (Ethernet, IP, TCP);
en.note.Exemple=3. application (SSL/TLS layer, HTTP headers issued and received before the authentication).
why=Les services exposés à des flux non maîtrisés (Internet) sont attaqués en continu. Ils doivent être durcis en priorité et surveillés pour détecter tout comportement anormal.
check=Liste des processus en écoute hors boucle locale (ss -tulnp). ss tronque les noms à 15 caractères : le nom complet est repris de /proc/PID/exe. Toujours « A VERIFIER » : le durcissement et la surveillance de chacun sont à examiner.
fix=Pour chaque service exposé : configuration durcie (guides ANSSI dédiés : OpenSSH, TLS…), cloisonnement (R65), journalisation centralisée (R71), détection d'intrusion (fail2ban, IDS).
en.why=Services exposed to uncontrolled traffic (Internet) are attacked continuously. They must be hardened first and monitored to detect any abnormal behaviour.
en.check=Lists the processes listening outside the loopback (ss -tulnp). ss cuts names to 15 characters: the full name is taken from /proc/PID/exe. Always "TO CHECK": the hardening and monitoring of each one must be examined.
en.fix=For each exposed service: hardened configuration (dedicated ANSSI guides: OpenSSH, TLS…), sandboxing (R65), centralised logging (R71), intrusion detection (fail2ban, IDS).
@R80
title=Réduire la surface d'attaque des services réseau
section=7.3
section_title=Services réseau
chapter=7. Configuration des services
guide=Tous les services réseau doivent être en écoute sur les interfaces réseau adéquates.
note.Information=La commande suivante permet de lister l’ensemble des services en écoute sur le réseau :
note.Information=| # sockstat
en.title=Minimizing the attack surface of network services
en.section_title=Network services
en.chapter=7. Services configuration
en.guide=All network services must be listening on the correct network interfaces.
en.note.Information=The following command lists all the services listening on the network:
en.note.Information=| # sockstat
why=Un service qui écoute sur toutes les interfaces (0.0.0.0, ::) est joignable depuis tous les réseaux, y compris ceux d'où il n'a pas à l'être (administration, Internet).
check=Liste des services en écoute (ss -tulnp), hors boucle locale et hors ports UDP de la plage éphémère (sockets client : navigateur, résolveur DNS). Aucun service sur toutes les interfaces : CONFORME ; sinon « A VERIFIER » avec la liste des services concernés.
fix=Lier chaque service à l'adresse utile (ListenAddress pour sshd, listen 10.0.0.5:80 pour nginx, bind-address pour MySQL), et compléter par un pare-feu (nftables).
remark=Un service sur toutes les interfaces n'est pas forcément un écart (serveur web public) : d'où « A VERIFIER » plutôt que NON CONFORME.
en.why=A service listening on all interfaces (0.0.0.0, ::) is reachable from every network, including those it should not be reachable from (administration, Internet).
en.check=Lists listening services (ss -tulnp), excluding the loopback and UDP ports in the ephemeral range (client sockets: browser, DNS resolver). No service on all interfaces: COMPLIANT; otherwise "TO CHECK" with the list of services concerned.
en.fix=Bind each service to the address it needs (ListenAddress for sshd, listen 10.0.0.5:80 for nginx, bind-address for MySQL), and add a firewall (nftables).
en.remark=A service on all interfaces is not necessarily a deviation (public web server): hence "TO CHECK" rather than NON-COMPLIANT.
#__ANSSI_KB_END__
#__ANSSI_HTML_BEGIN__
<!DOCTYPE html>
<html lang="fr" data-theme="dark">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">
<title>Audit ANSSI-BP-028 - scoring MIRE</title>
<style>
:root {
  --bg: #f6f7f9; --panel: #ffffff; --text: #1d2330; --muted: #5d6675; --line: #dde1e7; --code: #f1f3f6;
  --accent: #3b5bdb;
  --ok: #18753c; --ok-bg: #dcf3e3; --fail: #c9191e; --fail-bg: #fde4e4; --partial: #b34000; --partial-bg: #ffe9d6;
  --manual: #7a5b00; --manual-bg: #fbf0c4; --na: #5d6675; --na-bg: #eceef1; --skip: #5d6675; --skip-bg: #eceef1;
  --excl: #6a3fb5; --excl-bg: #ece4fa;
  --lvl-M: #6a9cf0; --lvl-I: #3a6fd8; --lvl-R: #1f4aa8; --lvl-E: #102a6b; --lvl-off: #e3e7ee; --lvl-off-text: #9aa3b1;
  --info: #0063cb; --info-bg: #e8f1fc; --warn: #b34000; --warn-bg: #fff1e5; --ex: #5d6675; --ex-bg: #f1f3f6;
  --shadow: 0 1px 2px rgba(16, 24, 40, .06), 0 1px 3px rgba(16, 24, 40, .08);
}
@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) {
  --bg: #12151b; --panel: #1b1f27; --text: #e6e9ef; --muted: #9aa3b1; --line: #2d333e; --code: #232833;
  --accent: #8b8bff;
  --ok: #5fd38a; --ok-bg: #173322; --fail: #ff7b7b; --fail-bg: #3a1a1c; --partial: #ffa860; --partial-bg: #3a2614;
  --manual: #f0cf5a; --manual-bg: #352d10; --na: #9aa3b1; --na-bg: #262b35; --skip: #9aa3b1; --skip-bg: #262b35;
  --excl: #c3a6ff; --excl-bg: #2b2140;
  --lvl-M: #6a9cf0; --lvl-I: #4f83ec; --lvl-R: #3366cc; --lvl-E: #2a4f9e; --lvl-off: #2a303b; --lvl-off-text: #6c7585;
  --info: #79b0ff; --info-bg: #17263b; --warn: #ffa860; --warn-bg: #33230f; --ex: #9aa3b1; --ex-bg: #232833;
} }
:root[data-theme="dark"] {
  --bg: #12151b; --panel: #1b1f27; --text: #e6e9ef; --muted: #9aa3b1; --line: #2d333e; --code: #232833;
  --accent: #8b8bff;
  --ok: #5fd38a; --ok-bg: #173322; --fail: #ff7b7b; --fail-bg: #3a1a1c; --partial: #ffa860; --partial-bg: #3a2614;
  --manual: #f0cf5a; --manual-bg: #352d10; --na: #9aa3b1; --na-bg: #262b35; --skip: #9aa3b1; --skip-bg: #262b35;
  --excl: #c3a6ff; --excl-bg: #2b2140;
  --lvl-M: #6a9cf0; --lvl-I: #4f83ec; --lvl-R: #3366cc; --lvl-E: #2a4f9e; --lvl-off: #2a303b; --lvl-off-text: #6c7585;
  --info: #79b0ff; --info-bg: #17263b; --warn: #ffa860; --warn-bg: #33230f; --ex: #9aa3b1; --ex-bg: #232833;
}
* { box-sizing: border-box; }
html { scroll-padding-top: 76px; }
body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.55 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
code, pre, .mono { font-family: ui-monospace, "SFMono-Regular", Menlo, Consolas, "Liberation Mono", monospace; font-size: 13px; }
a { color: var(--accent); }
.top { position: sticky; top: 0; z-index: 10; background: var(--panel); border-bottom: 1px solid var(--line); box-shadow: var(--shadow); }
.top-in { max-width: 1180px; margin: 0 auto; padding: 10px 20px; display: flex; align-items: center; gap: 16px; }
.brand { display: flex; align-items: center; gap: 10px; font-weight: 700; }
.brand .logo { width: 30px; height: 30px; border-radius: 7px; background: var(--accent); color: #fff; display: inline-flex; align-items: center; justify-content: center; font-size: 12px; font-weight: 800; letter-spacing: -.02em; }
.brand small { display: block; font-weight: 400; color: var(--muted); font-size: 12px; }
.top .sp { flex: 1; }
.btn { border: 1px solid var(--line); background: var(--panel); color: var(--text); border-radius: 6px; padding: 6px 12px; font: inherit; font-size: 13px; cursor: pointer; }
.btn:hover { border-color: var(--accent); }
main { max-width: 1180px; margin: 0 auto; padding: 20px; }
.meta { color: var(--muted); font-size: 13px; margin: 0 0 16px; display: flex; flex-wrap: wrap; gap: 4px 18px; }
.meta b { color: var(--text); font-weight: 600; }
.cards { display: grid; grid-template-columns: 1.15fr 1fr 1fr; gap: 14px; margin-bottom: 16px; }
.card { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; box-shadow: var(--shadow); }
.card h3 { margin: 0 0 8px; font-size: 12px; letter-spacing: .04em; text-transform: uppercase; color: var(--muted); font-weight: 600; }
.big { font-size: 26px; font-weight: 700; line-height: 1.2; }
.sub { color: var(--muted); font-size: 13px; margin-top: 6px; }
.verdict { display: inline-block; padding: 2px 10px; border-radius: 999px; font-size: 13px; font-weight: 700; vertical-align: middle; margin-left: 6px; }
.verdict.yes { background: var(--ok-bg); color: var(--ok); } .verdict.no { background: var(--fail-bg); color: var(--fail); }
.bar { height: 8px; background: var(--lvl-off); border-radius: 99px; overflow: hidden; margin-top: 10px; display: flex; }
.bar span { display: block; height: 100%; }
.mire { display: inline-flex; gap: 3px; vertical-align: middle; }
.mire i { font-style: normal; width: 20px; height: 20px; border-radius: 4px; display: inline-flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 700; background: var(--lvl-off); color: var(--lvl-off-text); }
.mire i.on-M { background: var(--lvl-M); color: #fff; } .mire i.on-I { background: var(--lvl-I); color: #fff; }
.mire i.on-R { background: var(--lvl-R); color: #fff; } .mire i.on-E { background: var(--lvl-E); color: #fff; }
.mire.lg i { width: 34px; height: 34px; font-size: 16px; border-radius: 6px; }
.mire.reached i[class^="on-"] { box-shadow: inset 0 0 0 2px rgba(255,255,255,.35); }
section.box { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 16px 18px; margin-bottom: 16px; box-shadow: var(--shadow); }
section.box > h2 { margin: 0 0 12px; font-size: 17px; }
table.lv { width: 100%; border-collapse: collapse; font-size: 14px; }
table.lv th { text-align: left; font-size: 12px; color: var(--muted); font-weight: 600; padding: 6px 8px; border-bottom: 1px solid var(--line); white-space: nowrap; }
table.lv td { padding: 9px 8px; border-bottom: 1px solid var(--line); vertical-align: middle; }
table.lv tr.target td { background: color-mix(in srgb, var(--accent) 6%, transparent); }
table.lv td.n { text-align: right; font-variant-numeric: tabular-nums; width: 46px; }
table.lv td.score { width: 220px; }
.lvname { display: flex; align-items: center; gap: 10px; }
.lvname b { display: block; } .lvname small { color: var(--muted); font-size: 12px; display: block; max-width: 420px; line-height: 1.4; }
.srcnote { color: var(--muted); font-size: 12px; font-style: italic; margin-top: 8px; }
.lvbadge { width: 28px; height: 28px; border-radius: 6px; color: #fff; display: inline-flex; align-items: center; justify-content: center; font-weight: 700; flex: none; }
.tag { display: inline-block; font-size: 11px; font-weight: 700; padding: 1px 7px; border-radius: 99px; margin-left: 6px; vertical-align: 1px; }
.tag.t { background: var(--accent); color: #fff; } .tag.r { background: var(--ok-bg); color: var(--ok); }
.pill { display: inline-block; white-space: nowrap; font-size: 12px; font-weight: 700; padding: 2px 9px; border-radius: 99px; letter-spacing: .01em; }
.s-OK { background: var(--ok-bg); color: var(--ok); } .s-FAIL { background: var(--fail-bg); color: var(--fail); }
.s-PARTIAL { background: var(--partial-bg); color: var(--partial); } .s-MANUAL { background: var(--manual-bg); color: var(--manual); }
.s-NA { background: var(--na-bg); color: var(--na); } .s-SKIPPED { background: var(--skip-bg); color: var(--skip); border: 1px dashed var(--skip); }
.s-EXCLUDED { background: var(--excl-bg); color: var(--excl); }
.c-OK { background: var(--ok); } .c-FAIL { background: var(--fail); } .c-PARTIAL { background: var(--partial); } .c-MANUAL { background: var(--manual); }
.c-NA { background: var(--na); opacity: .5; } .c-SKIPPED { background: var(--skip); opacity: .35; } .c-EXCLUDED { background: var(--excl); opacity: .6; }
.legend { display: flex; flex-wrap: wrap; gap: 8px 16px; font-size: 13px; color: var(--muted); margin-top: 12px; }
.legend span { display: inline-flex; align-items: center; gap: 6px; }
.legend i { width: 10px; height: 10px; border-radius: 3px; display: inline-block; }
.gaps { columns: 2; column-gap: 28px; margin: 0; padding: 0; list-style: none; }
.gaps li { break-inside: avoid; padding: 5px 0; border-bottom: 1px dashed var(--line); display: flex; gap: 8px; align-items: center; }
.gaps a { text-decoration: none; color: var(--text); } .gaps a:hover { color: var(--accent); }
.gaps .id { font-weight: 700; width: 38px; flex: none; }
.how { font-size: 14px; color: var(--text); }
.how summary { cursor: pointer; font-weight: 600; }
.how .cols { display: grid; grid-template-columns: 1fr 1fr; gap: 18px; margin-top: 10px; }
.how dl { margin: 0; display: grid; grid-template-columns: auto 1fr; gap: 6px 10px; align-items: baseline; }
.how dt { white-space: nowrap; } .how dd { margin: 0; color: var(--muted); }
.toolbar { background: var(--bg); padding: 10px 0; display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.toolbar input[type=search] { flex: 1 1 240px; min-width: 200px; padding: 8px 12px; border-radius: 8px; border: 1px solid var(--line); background: var(--panel); color: var(--text); font: inherit; }
.chip { border: 1px solid var(--line); background: var(--panel); color: var(--text); border-radius: 99px; padding: 4px 11px; font: inherit; font-size: 13px; cursor: pointer; display: inline-flex; gap: 6px; align-items: center; }
.chip[aria-pressed="false"] { opacity: .45; }
.chip .cnt { font-weight: 700; font-variant-numeric: tabular-nums; }
.chip .dot { width: 9px; height: 9px; border-radius: 3px; }
.grp { display: flex; gap: 6px; flex-wrap: wrap; align-items: center; }
.grp + .grp { padding-left: 8px; border-left: 1px solid var(--line); }
.count { color: var(--muted); font-size: 13px; margin: 4px 0 10px; }
h2.chap { font-size: 16px; margin: 22px 0 8px; color: var(--muted); font-weight: 600; }
details.item { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; margin-bottom: 8px; box-shadow: var(--shadow); }
details.item[open] { border-color: color-mix(in srgb, var(--accent) 45%, var(--line)); }
details.item.beyond > summary { opacity: .72; }
details.item > summary { list-style: none; cursor: pointer; display: grid; grid-template-columns: auto 48px 1fr auto auto; gap: 12px; align-items: center; padding: 10px 14px; }
details.item > summary::-webkit-details-marker { display: none; }
details.item > summary .id { font-weight: 700; font-variant-numeric: tabular-nums; }
details.item > summary .tt { min-width: 0; }
details.item > summary .tt small { display: block; color: var(--muted); font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
details.item > summary .chev { color: var(--muted); transition: transform .15s; }
details.item[open] > summary .chev { transform: rotate(90deg); }
.body { padding: 4px 18px 18px; border-top: 1px solid var(--line); }
.body h4 { margin: 18px 0 6px; font-size: 13px; text-transform: uppercase; letter-spacing: .04em; color: var(--muted); display: flex; align-items: center; gap: 8px; }
.body h4 .src { text-transform: none; letter-spacing: 0; font-weight: 400; font-size: 12px; }
.body p { margin: 6px 0; }
.result { border-radius: 8px; padding: 10px 14px; margin-top: 12px; }
.result ul { margin: 6px 0 0; padding-left: 20px; }
.result li { margin: 2px 0; }
.result .mono { word-break: break-all; }
.guide { border-left: 4px solid var(--accent); background: color-mix(in srgb, var(--accent) 5%, var(--panel)); border-radius: 0 8px 8px 0; padding: 10px 14px; }
.guide .gt { font-weight: 700; margin-bottom: 4px; }
.guide ul { margin: 4px 0; padding-left: 22px; } .guide ul ul { margin: 2px 0; }
.note { border-radius: 8px; padding: 8px 12px; margin-top: 8px; font-size: 14px; }
.note b { display: block; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; margin-bottom: 2px; }
.note.Information { background: var(--info-bg); } .note.Information b { color: var(--info); }
.note.Attention, .note.Mauvaise { background: var(--warn-bg); } .note.Attention b, .note.Mauvaise b { color: var(--warn); }
.note.Exemple { background: var(--ex-bg); } .note.Exemple b { color: var(--ex); }
pre.cfg { background: var(--code); border-radius: 6px; padding: 8px 10px; overflow-x: auto; margin: 6px 0; white-space: pre; }
pre.cfg .cm { color: var(--muted); }
.prose ul { margin: 4px 0; padding-left: 22px; }
details.code { margin-top: 8px; border: 1px solid var(--line); border-radius: 8px; }
details.code > summary { cursor: pointer; padding: 7px 12px; font-size: 13px; font-weight: 600; }
details.code > summary .mono { font-weight: 400; color: var(--muted); }
details.code pre { margin: 0; background: var(--code); border-top: 1px solid var(--line); border-radius: 0 0 8px 8px; overflow-x: auto; padding: 8px 0; }
details.code pre span.l { display: block; padding: 0 12px 0 0; white-space: pre; }
details.code pre span.l::before { content: attr(data-n); display: inline-block; width: 52px; padding-right: 12px; text-align: right; color: var(--lvl-off-text); user-select: none; }
details.code pre .cm { color: var(--muted); font-style: italic; }
details.code pre .kw { color: var(--accent); font-weight: 600; }
.sub-code { margin-left: 14px; }
.foot { color: var(--muted); font-size: 12px; margin-top: 16px; padding-top: 10px; border-top: 1px dashed var(--line); }
footer { max-width: 1180px; margin: 0 auto; padding: 10px 20px 40px; color: var(--muted); font-size: 12px; }
.drop { position: fixed; inset: 0; z-index: 50; background: color-mix(in srgb, var(--accent) 18%, transparent); display: none; align-items: center; justify-content: center; font-size: 22px; font-weight: 700; color: var(--accent); border: 4px dashed var(--accent); }
.drop.on { display: flex; }
.empty { text-align: center; padding: 80px 20px; }
.empty .zone { border: 2px dashed var(--line); border-radius: 12px; padding: 50px 20px; margin-top: 20px; color: var(--muted); }
.hidden { display: none !important; }
@media (max-width: 860px) {
  .cards { grid-template-columns: 1fr; } .gaps { columns: 1; } .how .cols { grid-template-columns: 1fr; }
  details.item > summary { grid-template-columns: auto 1fr auto; } details.item > summary .id { display: none; } details.item > summary .chev { display: none; }
  table.lv td.score { width: auto; } .toolbar { position: static; }
}
.langsw { display: inline-flex; border: 1px solid var(--line); border-radius: 6px; overflow: hidden; }
.langsw button { border: 0; background: var(--panel); color: var(--muted); font: inherit; font-size: 13px; font-weight: 700; padding: 6px 10px; cursor: pointer; }
.langsw button + button { border-left: 1px solid var(--line); }
.langsw button[aria-pressed="true"] { background: var(--accent); color: #fff; }
.langsw button:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; }
.warn { background: var(--partial-bg); color: var(--partial); border-radius: 8px; padding: 8px 12px; font-size: 13px; }
@media print {
  .top, .toolbar, .btn, .drop, .langsw { display: none !important; }
  body { background: #fff; font-size: 12px; } section.box, details.item, .card { box-shadow: none; break-inside: avoid-page; }
  details.item { break-inside: auto; }
}
</style>
</head>
<body>
<div class="top"><div class="top-in">
  <div class="brand"><span class="logo">MIRE</span><div><span id="brandT">Audit de conformité ANSSI-BP-028</span><small id="brandS">Recommandations de configuration d'un système GNU/Linux · scoring MIRE</small></div></div>
  <div class="sp"></div>
  <button class="btn" id="openBtn" type="button" title="Afficher un autre rapport JSON produit par BP028_checker.sh (lecture locale, rien n'est envoyé)">Ouvrir un rapport JSON</button>
  <div class="langsw" id="langSw" role="group" title="Langue du rapport"><button type="button" data-lang="fr" aria-pressed="true" lang="fr">FR</button><button type="button" data-lang="en" aria-pressed="false" lang="en">EN</button></div>
  <button class="btn" id="themeBtn" type="button" title="Basculer thème clair / sombre">Thème</button>
  <input type="file" id="fileIn" accept=".json,application/json" class="hidden">
</div></div>
<main id="app"></main>
<footer id="foot"></footer>
<div class="drop" id="drop">Déposer un rapport JSON BP028_checker.sh</div>
<script type="application/json" id="anssi-data">
__ANSSI_DATA__
</script>
<script>
(function () {
  "use strict";
  var LEVELS = ["M", "I", "R", "E"];
  var STATUSES = ["OK", "FAIL", "PARTIAL", "MANUAL", "NA", "SKIPPED", "EXCLUDED"];
  var LNUM = { M: 1, I: 2, R: 3, E: 4 };

  // Interface texts, in French and English
  var I18N = {
    fr: {
      LNAME: { M: "Minimal", I: "Intermédiaire", R: "Renforcé", E: "Élevé" },
      // LDESC: exact text of Table 1 of the French guide (§1.2, « Grille de lecture des niveaux de durcissement »)
      LDESC: { M: "Recommandation de niveau minimal. À mettre en œuvre systématiquement sur tout système.", I: "Recommandation de niveau intermédiaire. A mettre en œuvre dès que possible sur la plupart des systèmes dès que les recommandations de niveau minimal sont appliquées.", R: "Recommandation de niveau renforcé. A mettre en œuvre sur des systèmes ayant un fort besoin de sécurité ou ayant plusieurs applications à isoler les unes des autres sur le même système.", E: "Recommandation de niveau élevé. A ne mettre en œuvre que si les ressources internes ont les compétences et le temps nécessaire pour assurer leur maintien régulier sous peine de dégrader la sécurité du système. Celles-ci peuvent cependant apporter un gain de sécurité important." },
      LDESCSRC: "Texte du guide ANSSI-BP-028, tableau 1 (§1.2) « Grille de lecture des niveaux de durcissement »",
      SLABEL: { OK: "Conforme", FAIL: "Non conforme", PARTIAL: "Partiel", MANUAL: "À vérifier", NA: "N/A", SKIPPED: "Ignoré", EXCLUDED: "Exclu" },
      SDESC: { OK: "vérification automatique réussie", FAIL: "vérification automatique en échec", PARTIAL: "une partie seulement des points est conforme : compte comme un échec", MANUAL: "analyse humaine nécessaire (organisationnel, contexte) : hors score", NA: "ne s'applique pas à ce système : hors score", SKIPPED: "non évalué (droits root, --fast) : empêche d'atteindre le niveau", EXCLUDED: "exception déclarée (--exclude) : hors score" },
      NOTE: { Information: "Information", Attention: "Attention", Exemple: "Exemple", "Mauvaise pratique": "Mauvaise pratique" },
      locale: "fr-FR",
      brand: "Audit de conformité ANSSI-BP-028", brandSub: "Recommandations de configuration d'un système GNU/Linux · scoring MIRE",
      open: "Ouvrir un rapport JSON", openTip: "Afficher un autre rapport JSON produit par BP028_checker.sh (lecture locale, rien n'est envoyé)",
      theme: "Thème", themeTip: "Basculer thème clair / sombre", langTip: "Langue du rapport", drop: "Déposer un rapport JSON BP028_checker.sh",
      mireTip: function (n) { return "Marquage MIRE : niveau " + n; },
      docTitle: function (h, a) { return "Audit ANSSI-BP-028 — " + h + " — " + (a ? "niveau " + a : "aucun niveau atteint"); },
      host: "Machine", os: "Système", kernel: "Noyau", date: "Audit du", rights: "Droits", tool: "Outil", rootNo: "utilisateur (contrôles root ignorés)",
      cAch: "Niveau MIRE atteint", notComputed: "non calculé", none: "Aucun",
      partialAudit: "Audit partiel (--only) : le niveau atteint n'est pas calculé.",
      container: "Conteneur",
      containerNote: function (c) { return "Audit d'un conteneur (" + c + ") : le noyau, le démarrage et le matériel relèvent de l'hôte. Les recommandations correspondantes sont N/A ici et doivent être auditées sur l'hôte ; le niveau calculé ne couvre que le périmètre du conteneur."; },
      achYes: function (L) { return "Tous les contrôles automatiques de M à " + L + " sont conformes."; },
      achNo: function (n) { return "Le niveau Minimal n'est pas atteint : " + n + " écart(s) de niveau M."; },
      cTarget: "Niveau visé", reached: "ATTEINT", notReached: "NON ATTEINT",
      targetSub: function (ok, tot, L, p) { return ok + " / " + tot + " contrôles automatiques conformes de M à " + L + " (" + p + " %)"; },
      cTodo: function (L) { return "Reste à traiter (jusqu'à " + L + ")"; }, gapsN: function (n) { return n + " écart(s)"; },
      manualN: function (n) { return n + " recommandation(s) à vérifier manuellement"; },
      skippedN: function (n) { return n + " contrôle(s) ignoré(s)" + (n ? " : relancer en root, sans --fast" : ""); },
      excl: function (l) { return "Exceptions déclarées : " + (l || "aucune"); },
      synth: "Synthèse MIRE par niveau", thLevel: "Niveau", thScore: "Score du niveau", thCumul: "Cumulé M → niveau", tagTarget: "visé", tagReached: "atteint",
      barTip: function (n) { return "Répartition des " + n + " recommandations du niveau"; },
      how: "Comment lire ce rapport",
      how1: "Le guide ANSSI-BP-028 marque chaque recommandation d'un niveau de durcissement M, I, R ou E (marquage MIRE). Les niveaux sont cumulatifs : viser R, c'est appliquer M, I et R.",
      how2: "Score du niveau = conformes / (conformes + non conformes + partiels), sur les seules recommandations du niveau. Cumulé = même calcul de M jusqu'au niveau.",
      how3: "Un niveau est atteint quand tous ses contrôles automatiques, et ceux des niveaux inférieurs, sont conformes et ont tous été évalués. Les « À vérifier » restent à confirmer par un humain.",
      gapsTitle: function (n) { return "Écarts à corriger pour atteindre le niveau " + n + " (par priorité MIRE)"; },
      search: "Rechercher (R8, sysctl, sudo, pti…)", searchLbl: "Rechercher", levelTip: function (n) { return "Niveau " + n; },
      scope: "Jusqu'au niveau visé", scopeTip: "Masquer les recommandations au-delà du niveau visé", expand: "Tout déplier", collapse: "Tout replier",
      beyond: " · au-delà du niveau visé", count: function (s, t) { return s + " recommandation(s) affichée(s) sur " + t; },
      hGuide: "Recommandation ANSSI", hGuideSrc: function (s, t) { return "— guide §" + s + " " + t; },
      hWhy: "Pourquoi", hCheck: "Comment l'audit le vérifie", hFix: "Correction", hRemarks: "Limites et remarques de l'audit",
      codeMain: "Code source du contrôle", codeLines: function (f, a, b) { return "— " + f + ", lignes " + a + (b > a ? "–" + b : ""); },
      codeFn: function (h) { return "Fonction " + h + "()"; }, codeData: function (v) { return "Données préparées : " + v; },
      blockLabel: function (l) { return l; },
      foot: function (g) { return "Encadré « Recommandation ANSSI » : texte du guide " + g + " (ANSSI, Licence Ouverte v2.0). Pourquoi, méthode de contrôle, correction et limites : rédaction propre à l'outil d'audit."; },
      footer: function (tool, g) { return "Rapport généré par " + tool + " d'après le guide " + g + " (« Recommandations de configuration d'un système GNU/Linux », ANSSI, 03/10/2022). Outil indépendant, non affilié à l'ANSSI. Ce rapport est un fichier local : il ne charge aucune ressource externe. Les résultats décrivent l'état de la machine au moment de l'audit."; },
      noEn: "",
      badFile: "Ce fichier n'est pas un rapport JSON BP028_checker.sh.", badJson: "JSON illisible : ",
      emptyTitle: "Visionneuse de rapports BP028_checker.sh",
      emptyText: "Ouvrez ou déposez un rapport JSON produit par « BP028_checker.sh -j rapport.json ». Le fichier est lu localement par le navigateur : rien n'est envoyé.",
      emptyZone: "Déposer un fichier JSON ici"
    },
    en: {
      LNAME: { M: "Minimal", I: "Intermediary", R: "Enhanced", E: "High" },
      // LDESC: exact text of Table 1 of the English guide (§1.2, "Hardening Level Reading Table")
      LDESC: { M: "Minimal level recommendations. To be implemented systematically on every system.", I: "Intermediary level recommendations. To be implemented as soon as possible on most systems once the minimal level recommendations are applied.", R: "Enhanced level recommendations. To be implemented on systems in need of stronger security or that have multiple applications that must be isolated from each other.", E: "High level recommendations. To be implemented only if the internal resources have enough skills and time to maintain them, otherwise the security of the system may be degraded. However, these recommendations can bring huge security improvements." },
      LDESCSRC: "Text of guide ANSSI-BP-028-EN, Table 1 (§1.2) \"Hardening Level Reading Table\"",
      SLABEL: { OK: "Compliant", FAIL: "Non-compliant", PARTIAL: "Partial", MANUAL: "To check", NA: "N/A", SKIPPED: "Skipped", EXCLUDED: "Excluded" },
      SDESC: { OK: "automatic check passed", FAIL: "automatic check failed", PARTIAL: "only part of the items comply: counts as a failure", MANUAL: "human review needed (organisational, context): not scored", NA: "does not apply to this system: not scored", SKIPPED: "not assessed (root rights, --fast): prevents reaching the level", EXCLUDED: "declared exception (--exclude): not scored" },
      NOTE: { Information: "Information", Attention: "Warning", Exemple: "Example", "Mauvaise pratique": "Bad practice" },
      locale: "en-GB",
      brand: "ANSSI-BP-028 compliance audit", brandSub: "Configuration recommendations of a GNU/Linux system · MIRE scoring",
      open: "Open a JSON report", openTip: "Display another JSON report produced by BP028_checker.sh (read locally, nothing is sent)",
      theme: "Theme", themeTip: "Toggle light / dark theme", langTip: "Report language", drop: "Drop an BP028_checker.sh JSON report",
      mireTip: function (n) { return "MIRE marking: " + n + " level"; },
      docTitle: function (h, a) { return "ANSSI-BP-028 audit — " + h + " — " + (a ? a + " level" : "no level reached"); },
      host: "Host", os: "System", kernel: "Kernel", date: "Audited on", rights: "Rights", tool: "Tool", rootNo: "user (root checks skipped)",
      cAch: "MIRE level reached", notComputed: "not computed", none: "None",
      partialAudit: "Partial audit (--only): the level reached is not computed.",
      container: "Container",
      containerNote: function (c) { return "Audit of a container (" + c + "): the kernel, boot chain and hardware belong to the host. The related recommendations are N/A here and must be audited on the host; the computed level only covers the container's scope."; },
      achYes: function (L) { return "Every automatic check from M to " + L + " is compliant."; },
      achNo: function (n) { return "The Minimal level is not reached: " + n + " level M deviation(s)."; },
      cTarget: "Target level", reached: "REACHED", notReached: "NOT REACHED",
      targetSub: function (ok, tot, L, p) { return ok + " / " + tot + " automatic checks compliant from M to " + L + " (" + p + " %)"; },
      cTodo: function (L) { return "Remaining (up to " + L + ")"; }, gapsN: function (n) { return n + " deviation(s)"; },
      manualN: function (n) { return n + " recommendation(s) to check manually"; },
      skippedN: function (n) { return n + " check(s) skipped" + (n ? ": rerun as root, without --fast" : ""); },
      excl: function (l) { return "Declared exceptions: " + (l || "none"); },
      synth: "MIRE summary per level", thLevel: "Level", thScore: "Level score", thCumul: "Cumulative M → level", tagTarget: "target", tagReached: "reached",
      barTip: function (n) { return "Breakdown of the " + n + " recommendations of the level"; },
      how: "How to read this report",
      how1: "The ANSSI-BP-028 guide marks each recommendation with a hardening level M, I, R or E (MIRE marking). Levels are cumulative: targeting R means applying M, I and R.",
      how2: "Level score = compliant / (compliant + non-compliant + partial), over the recommendations of that level only. Cumulative = same calculation from M up to the level.",
      how3: "A level is reached when all its automatic checks, and those of the lower levels, are compliant and have all been assessed. \"To check\" items still need human confirmation.",
      gapsTitle: function (n) { return "Deviations to fix to reach the " + n + " level (by MIRE priority)"; },
      search: "Search (R8, sysctl, sudo, pti…)", searchLbl: "Search", levelTip: function (n) { return n + " level"; },
      scope: "Up to target level", scopeTip: "Hide recommendations beyond the target level", expand: "Expand all", collapse: "Collapse all",
      beyond: " · beyond the target level", count: function (s, t) { return s + " of " + t + " recommendation(s) shown"; },
      hGuide: "ANSSI recommendation", hGuideSrc: function (s, t) { return "— guide §" + s + " " + t; },
      hWhy: "Why", hCheck: "How the audit checks it", hFix: "Remediation", hRemarks: "Audit limitations and remarks",
      codeMain: "Source code of the check", codeLines: function (f, a, b) { return "— " + f + ", line" + (b > a ? "s " + a + "–" + b : " " + a); },
      codeFn: function (h) { return "Function " + h + "()"; }, codeData: function (v) { return "Prepared data: " + v; },
      blockLabel: function (l) { return l.replace(/^Boucle commune aux controles R15 a R27$/, "Loop shared by checks R15 to R27").replace(/^Ligne du tableau pour /, "Table row for ").replace(/^Controle /, "Check "); },
      foot: function (g) { return "\"ANSSI recommendation\" box: text of the official English edition of the guide, " + g + " (ANSSI, Open Licence v2.0)."; },
      footer: function (tool, g) { return "Report generated by " + tool + " based on the guide " + g + " (\"Configuration recommendations of a GNU/Linux system\", ANSSI, 03/10/2022). Independent tool, not affiliated with ANSSI. This report is a local file: it loads no external resource. Results describe the state of the machine at audit time."; },
      noEn: "No English text in this report (older version): French text shown.",
      badFile: "This file is not an BP028_checker.sh JSON report.", badJson: "Unreadable JSON: ",
      emptyTitle: "BP028_checker.sh report viewer",
      emptyText: "Open or drop a JSON report produced by \"BP028_checker.sh -j report.json\". The file is read locally by the browser: nothing is sent.",
      emptyZone: "Drop a JSON file here"
    }
  };
  // Findings produced in French by the script: translated by fragments (longest first)
  var FINDINGS_EN = [["Verifier que la base de scellement est signee (cle non stockee en clair) ou stockee hors de la machine", "Check that the sealing database is signed (key not stored in clear) or stored off the machine"], ["Verifier le remplacement des secrets par defaut (comptes, cles, certificats) apres installation", "Check that default secrets (accounts, keys, certificates) were replaced after installation"], ["Verifier le cloisonnement des services (namespaces, seccomp, cgroups)", "Check service sandboxing (namespaces, seccomp, cgroups)"], ["verification periodique non planifiee", "no periodic check scheduled"], ["Verification des signatures desactivee :", "Signature verification disabled:"], ["Valeur(s) moins restrictive(s) que 0077 : ", "Value(s) less restrictive than 0077: "], ["Utilisateur SELinux par defaut : ", "Default SELinux user: "], ["Un compte d'administration de l'annuaire est utilise par NSS/PAM", "A directory administrator account is used by NSS/PAM"], ["UMASK 0077 pour les shells; UMASK des services (UMask=0027) a verifier", "UMASK 0077 for shells; service UMASK (UMask=0027) to check"], ["UKI lancee sans Secure Boot : la ligne de commande peut etre remplacee depuis le firmware", "UKI started without Secure Boot: the command line can be replaced from the firmware"], ["Tous les repertoires inscriptibles par tous ont le sticky bit et appartiennent a root", "Every world-writable directory has the sticky bit and is owned by root"], ["Systeme demarre en mode BIOS (legacy) : pas de Secure Boot", "System booted in BIOS (legacy) mode: no Secure Boot"], ["systemd-boot sans mot de passe possible, mais edition de la ligne de commande desactivee (editor no)", "systemd-boot cannot have a password, but command line editing is disabled (editor no)"], ["systemd-boot : edition des options autorisee (ajouter 'editor no' dans loader.conf)", "systemd-boot: option editing allowed (add 'editor no' to loader.conf)"], ["systemd-analyze security n'a retourne aucun service", "systemd-analyze security returned no service"], ["Support des modules desactive (CONFIG_MODULES non defini)", "Module support disabled (CONFIG_MODULES not set)"], ["ss absent : lister les services en ecoute", "ss missing: list the listening services"], ["Specifique a l'architecture ", "Specific to the architecture "], ["(systeme : ", "(system: "], ["Sockets/pipes a la racine d'un repertoire temporaire partage : ", "Sockets/pipes at the top of a shared temporary directory: "], ["Signatures verifiees ; verifier que seuls des depots officiels ou internes sont configures", "Signatures verified; check that only official or internal repositories are configured"], ["setroubleshoot installe", "setroubleshoot installed"], ["setroubleshoot absent", "setroubleshoot missing"], ["Services generalement inutiles sur un serveur :", "Services usually unneeded on a server:"], ["Services exposes a durcir et surveiller : ", "Exposed services to harden and monitor: "], ["Service de messagerie en ecoute hors boucle locale : ", "Mail service listening outside the loopback: "], ["Serveur graphique (X/Xwayland) installe ; ", "Display server (X/Xwayland) installed; "], ["paquets installes : justifier chaque paquet", "packages installed: justify each package"], ["paquets installes", "packages installed"], ["semanage absent : verifier 'semanage login -l'", "semanage missing: check 'semanage login -l'"], ["SELinux non supporte par la distribution", "SELinux not supported by the distribution"], ["SELinux : mode courant enforcing=", "SELinux: current mode enforcing="], [", configuration SELINUX=", ", configuration SELINUX="], ["SELinux en mode enforcing", "SELinux in enforcing mode"], ["SELinux enforcing, politique ", "SELinux enforcing, policy "], ["SELinux charge mais en mode permissive", "SELinux loaded but in permissive mode"], ["SELinux non actif", "SELinux not active"], ["SELinux utilise", "SELinux in use"], ["Secure Boot inactif : ligne de commande et initramfs non verifies", "Secure Boot disabled: command line and initramfs not verified"], ["Secure Boot inactif", "Secure Boot disabled"], ["Secure Boot desactive", "Secure Boot disabled"], ["Secure Boot actif", "Secure Boot enabled"], ["Processus executes sous le compte partage nobody : ", "Processes running under the shared nobody account: "], ["Privilegier les depots et paquets durcis proposes par la distribution", "Prefer the hardened repositories and packages offered by the distribution"], ["Pile IPv6 desactivee", "IPv6 stack disabled"], ["Pas d'Unified Kernel Image detectee : la ligne de commande et l'initramfs ne sont pas signes", "No Unified Kernel Image detected: the command line and initramfs are not signed"], ["pas de journalisation auditd des execve", "no auditd logging of execve"], ["Pas de joker ni de commande ALL", "No wildcard and no ALL command"], ["Pas d'annuaire distant", "No remote directory"], ["Pas d'alias pour root dans /etc/aliases", "No alias for root in /etc/aliases"], ["pam_passwdqc configure", "pam_passwdqc configured"], ["pam_namespace/pam_mktemp configure", "pam_namespace/pam_mktemp configured"], ["Options absentes de la configuration du noyau (compilateur ou version non concernes ?)", "Options missing from the kernel configuration (compiler or version not concerned?)"], ["NSS via winbind : verifier la signature/chiffrement SMB", "NSS through winbind: check SMB signing/encryption"], ["NSS utilise NIS (aucune protection du canal)", "NSS uses NIS (no channel protection)"], ["NSS en mode compat : verifier l'usage eventuel de NIS", "NSS in compat mode: check for possible NIS use"], ["NOEXEC n'est pas applique par defaut : toutes les commandes sudo peuvent lancer des sous-processus", "NOEXEC is not applied by default: every sudo command can start sub-processes"], ["Ni TMOUT (shells) ni StopIdleSessionSec (systemd-logind) configure", "Neither TMOUT (shells) nor StopIdleSessionSec (systemd-logind) configured"], ["Ni pam_namespace ni pam_mktemp : repertoire temporaire partage entre utilisateurs", "Neither pam_namespace nor pam_mktemp: temporary directory shared between users"], ["Mot de passe GRUB defini", "GRUB password set"], ["mokutil absent : verifier le contenu des variables PK/KEK/db", "mokutil missing: check the content of the PK/KEK/db variables"], [": verifier le chiffrement et l'authentification du serveur", ": check encryption and server authentication"], [": canal chiffre et serveur authentifie", ": encrypted channel and authenticated server"], ["modifications de /etc", "changes to /etc"], ["Mises a jour automatiques : ", "Automatic updates: "], ["Messagerie limitee a la boucle locale", "Mail limited to the loopback"], ["LSM Yama non charge (kernel.yama.ptrace_scope absent)", "Yama LSM not loaded (kernel.yama.ptrace_scope missing)"], ["Les utilisateurs sont associes par defaut a ", "Users are mapped by default to "], ["Journaux non accessibles a tous ; verifier qu'ils sont dedies par service et non modifiables par le service", "Logs not accessible to everyone; check that they are dedicated per service and not writable by the service"], ["Journaux lisibles ou modifiables par tous : ", "World-readable or world-writable logs: "], ["Journalisation locale uniquement (", "Local logging only ("], [") : pas de centralisation des journaux", "): logs are not centralised"], ["Journalisation locale (", "Local logging ("], [") et export distant configures", ") and remote export configured"], ["IPv6 utilise (adresses globales configurees) : le plan IPv6 doit etre securise comme IPv4", "IPv6 in use (global addresses configured): IPv6 must be secured like IPv4"], ["IPv6 desactive par sysctl mais ipv6.disable=1 absent de la ligne de commande du noyau", "IPv6 disabled by sysctl but ipv6.disable=1 missing from the kernel command line"], ["IPv6 actif sans adresse globale : desactiver la pile s'il n'est pas utilise", "IPv6 active without a global address: disable the stack if it is not used"], ["iommu=force present (", "iommu=force present ("], ["IOMMU actives)", "active IOMMUs)"], ["Fonctionnalites potentiellement inutiles actives :", "Potentially unneeded features enabled:"], ["/etc/shadow illisible", "/etc/shadow unreadable"], ["Etat du Secure Boot indeterminable (installer mokutil)", "Secure Boot state cannot be determined (install mokutil)"], ["En ecoute sur toutes les interfaces (a restreindre) : ", "Listening on all interfaces (to restrict): "], ["dans login.defs", " in login.defs"], ["empreintes faibles (MD5/DES/SHA-256) : ", "weak hashes (MD5/DES/SHA-256): "], ["empreintes dans /etc/passwd : ", "hashes in /etc/passwd: "], ["Editeurs autorises directement via sudo (utiliser sudoedit) : ", "Editors allowed directly through sudo (use sudoedit): "], ["Directive iommu=force absente de la ligne de commande du noyau (", "iommu=force directive missing from the kernel command line ("], ["Des cles Microsoft prechargees sont presentes dans la base db UEFI", "Preloaded Microsoft keys are present in the UEFI db database"], ["Demarrage via une Unified Kernel Image (systemd-stub) sous Secure Boot", "Booted from a Unified Kernel Image (systemd-stub) under Secure Boot"], ["Demarrage direct d'une UKI sous Secure Boot : pas de chargeur a proteger, ligne de commande integree et signee (menu du firmware : voir R2)", "UKI booted directly under Secure Boot: no bootloader to protect, command line embedded and signed (firmware menu: see R2)"], ["Creation des processus journalisee par auditd (execve)", "Process creation logged by auditd (execve)"], ["Controle de robustesse actif mais minlen=", "Strength check active but minlen="], ["(< 12 recommande)", "(< 12 recommended)"], ["Controle de robustesse actif", "Strength check active"], ["configuration non verrouillee (-e 2)", "configuration not locked (-e 2)"], ["Configuration de l'annuaire illisible", "Directory configuration unreadable"], ["Configuration de compilation du noyau introuvable", "Kernel build configuration not found"], ["Configuration BIOS/UEFI non verifiable depuis le systeme (mot de passe, peripheriques de demarrage...)", "BIOS/UEFI configuration cannot be checked from the system (password, boot devices...)"], ["Comptes utilisateur actifs a justifier :", "Active user accounts to justify:"], ["Compte root verrouille, administration via sudo", "root account locked, administration through sudo"], ["compte root non verrouille", "root account not locked"], ["Compte de consultation dedie", "Dedicated lookup account"], ["Composants de cloisonnement a durcir :", "Isolation components to harden:"], ["client DHCP actif (a justifier sur un serveur)", "DHCP client active (to justify on a server)"], ["Chargeur de demarrage non identifie (ni GRUB, ni systemd-boot, ni UKI)", "Bootloader not identified (neither GRUB, systemd-boot nor UKI)"], ["chargement de modules", "module loading"], ["/boot reserve a root mais monte automatiquement (option noauto conseillee)", "/boot restricted to root but mounted automatically (noauto option advised)"], ["/boot accessible uniquement par root", "/boot accessible only by root"], ["/boot accessible a d'autres utilisateurs que root (mode ", "/boot accessible to users other than root (mode "], ["Bases utilisateur locales uniquement", "Local user databases only"], ["base AIDE non initialisee", "AIDE database not initialised"], ["auditd n'est pas actif", "auditd is not running"], ["auditd actif ; regles manquantes : ", "auditd running; missing rules: "], ["Aucun UMASK defini dans /etc/profile, /etc/login.defs ni pam_umask (defaut 0022)", "No UMASK set in /etc/profile, /etc/login.defs or pam_umask (default 0022)"], ["Aucun service sous nobody ; verifier que chaque service metier a son propre compte", "No service under nobody; check that each business service has its own account"], ["Aucun service en ecoute sur toutes les interfaces", "No service listening on all interfaces"], ["Aucun service de journalisation actif", "No logging service running"], ["Aucun service de messagerie", "No mail service"], ["Aucun service courant superflu detecte ; verifier la liste (systemctl list-units --type service)", "No common superfluous service detected; review the list (systemctl list-units --type service)"], ["Aucun outil de scellement (AIDE, Tripwire, Samhain...)", "No sealing tool (AIDE, Tripwire, Samhain...)"], ["Aucun outil de scellement", "No sealing tool"], ["Aucun moteur de conteneurs ou de virtualisation detecte", "No container or virtualisation engine detected"], ["Aucun mot de passe GRUB (password_pbkdf2) dans ", "No GRUB password (password_pbkdf2) in "], ["Aucun mecanisme de mise a jour automatique detecte : verifier la procedure de mise a jour de securite", "No automatic update mechanism detected: check the security update procedure"], ["Aucun LSM de type MAC actif (SELinux, AppArmor)", "No MAC-type LSM active (SELinux, AppArmor)"], ["Aucun fichier orphelin", "No orphan file"], ["Aucun executable setuid/setgid root", "No setuid/setgid root executable"], ["Aucune socket ni pipe a la racine de /tmp, /var/tmp, /dev/shm", "No socket or pipe at the top of /tmp, /var/tmp, /dev/shm"], ["Aucune regle sudo a destination de root", "No sudo rule targeting root"], ["Aucune regle avec EXEC", "No rule with EXEC"], ["Aucune negation", "No negation"], ["Aucune fonctionnalite a risque connue detectee ; revoir la configuration des services (SMTP, NTP, DNS...)", "No known risky feature detected; review the service configuration (SMTP, NTP, DNS...)"], ["Aucun editeur appele directement", "No editor called directly"], ["Aucune cle Microsoft dans db : verifier que les cles sont propres a l'organisation", "No Microsoft key in db: check that the keys belong to the organisation"], ["Aucune authentification distante via PAM", "No remote authentication through PAM"], ["Aucun controle de robustesse des mots de passe dans PAM (pam_pwquality, pam_passwdqc)", "No password strength check in PAM (pam_pwquality, pam_passwdqc)"], ["Appliquer la note ANSSI 'Recommandations de configuration materielle de postes clients et serveurs x86'", "Apply the ANSSI note 'Hardware configuration recommendations for x86 clients and servers'"], ["AppArmor non supporte par ce noyau", "AppArmor not supported by this kernel"], ["AppArmor disponible mais desactive", "AppArmor available but disabled"], ["AppArmor actif mais aucun profil charge", "AppArmor active but no profile loaded"], ["AppArmor actif", "AppArmor active"], ["AppArmor utilise", "AppArmor in use"], ["Annuaire utilise : verifier le compte de consultation", "Directory in use: check the lookup account"], ["Annuaire interroge via un canal TLS authentifie", "Directory queried over an authenticated TLS channel"], ["Alias root defini", "root alias set"], ["sans sticky bit :", "without sticky bit:"], ["non detenu(s) par root :", "not owned by root:"], ["service(s) UNSAFE, ", " UNSAFE service(s), "], ["service(s) cloisonne(s)", "service(s) sandboxed"], ["profil(s) charge(s) en mode enforce", "profile(s) loaded in enforce mode"], ["executable(s) setuid/setgid root a justifier :", "setuid/setgid root executable(s) to justify:"], ["executable(s) setuid/setgid, tous issus de paquets", "setuid/setgid executable(s), all from packages"], ["executable(s) setuid/setgid a verifier (gestionnaire de paquets non supporte)", "setuid/setgid executable(s) to check (unsupported package manager)"], ["executable(s) setuid/setgid hors paquets :", "setuid/setgid executable(s) outside packages:"], ["executable uniquement par le groupe ", " executable only by group "], ["executable par tous (", " executable by everyone ("], ["service(s) reseau exposes : verifier qu'ils sont heberges dans des environnements distincts", "exposed network service(s): check that they are hosted in distinct environments"], ["regle(s) sudo utilisant une negation (contournable)", "sudo rule(s) using a negation (can be bypassed)"], ["regle(s) sudo a destination de root/ALL : limiter aux cas strictement necessaires", "sudo rule(s) targeting root/ALL: limit to strictly necessary cases"], ["regle(s) avec EXEC a justifier", "rule(s) with EXEC to justify"], ["regle(s) autorisant toute commande (ALL), ", "rule(s) allowing any command (ALL), "], ["regle(s) avec joker '*'", "rule(s) with the '*' wildcard"], ["fichier(s) sans proprietaire connu :", "file(s) without a known owner:"], ["executable(s) avec capabilities ; ", "executable(s) with capabilities; "], ["processus en ecoute reseau : analyser les privileges de chacun", "processes listening on the network: analyse the privileges of each"], ["processus non confine(s) malgre un profil", "unconfined process(es) despite a profile"], ["profil(s) en mode complain, ", "profile(s) in complain mode, "], ["service(s) EXPOSED (systemd-analyze security)", "service(s) EXPOSED (systemd-analyze security)"], ["compte(s) de service desactive(s); actifs : ", "service account(s) disabled; active: "], ["fichier(s) conforme(s); trop permissifs : ", "file(s) compliant; too permissive: "], ["parametre(s) present(s); manquant(s) : ", "parameter(s) present; missing: "], ["point(s) de montage conforme(s); ecarts : ", "mount point(s) compliant; deviations: "], ["conforme(s); non conforme(s) : ", "compliant; non-compliant: "], ["non conforme(s) : ", "non-compliant: "], ["Booleens non conformes : ", "Non-compliant booleans: "], ["Directives Defaults manquantes : ", "Missing Defaults directives: "], ["Outil :", "Tool:"], ["base et planification presentes", "database and schedule present"], ["controle long ignore (--fast)", "long check skipped (--fast)"], [" non separe", " not separate"], [" sans ", " without "], [" (attendu ", " (expected "], ["mot de passe actif", "active password"], ["sans mot de passe", "no password"], ["rpcbind(sans-NFS)", "rpcbind(without-NFS)"], ["serveur-X", "X-server"], ["sudo non installe", "sudo not installed"], ["sudo absent", "sudo missing"], ["=absent", "=missing"], ["aucune", "none"], ["aucun", "none"], ["compte(s) de service desactive(s)", "service account(s) disabled"], ["fichier(s) conforme(s)", "file(s) compliant"], ["parametre(s) present(s)", "parameter(s) present"], ["point(s) de montage conforme(s)", "mount point(s) compliant"], ["manquant(s) : ", "missing: "], ["trop permissifs : ", "too permissive: "], ["ecarts : ", "deviations: "], ["actifs : ", "active: "], ["conforme(s)", "compliant"], ["Aucun service sous nobody", "No service under nobody"], ["verifier que chaque service metier a son propre compte", "check that each business service has its own account"], ["Serveur graphique (X/Xwayland) installe", "Display server (X/Xwayland) installed"], ["Signatures verifiees", "Signatures verified"], ["verifier que seuls des depots officiels ou internes sont configures", "check that only official or internal repositories are configured"], ["Aucune fonctionnalite a risque connue detectee", "No known risky feature detected"], ["revoir la configuration des services (SMTP, NTP, DNS...)", "review the service configuration (SMTP, NTP, DNS...)"], ["Journaux non accessibles a tous", "Logs not accessible to everyone"], ["verifier qu'ils sont dedies par service et non modifiables par le service", "check that they are dedicated per service and not writable by the service"], ["Aucun service courant superflu detecte", "No common superfluous service detected"], ["verifier la liste (systemctl list-units --type service)", "review the list (systemctl list-units --type service)"], ["executable(s) avec capabilities", "executable(s) with capabilities"], ["auditd actif", "auditd running"], ["regles manquantes : ", "missing rules: "], ["UMASK 0077 pour les shells", "UMASK 0077 for shells"], ["UMASK des services (UMask=0027) a verifier", "service UMASK (UMask=0027) to check"], [" : restreindre a un groupe dedie (ex. 4750 root:sudogrp)", ": restrict to a dedicated group (e.g. 4750 root:sudogrp)"], ["Aucun mot de passe GRUB defini (password_pbkdf2, ou GRUB2_PASSWORD dans user.cfg) : ", "No GRUB password set (password_pbkdf2, or GRUB2_PASSWORD in user.cfg): "], ["pam_namespace charge mais aucun repertoire temporaire polyinstancie dans /etc/security/namespace.conf", "pam_namespace loaded but no temporary directory polyinstantiated in /etc/security/namespace.conf"], ["pam_namespace configure (repertoires polyinstancies : ", "pam_namespace configured (polyinstantiated directories: "], ["pam_mktemp configure", "pam_mktemp configured"], [" (non persiste au demarrage)", " (not persisted for boot)"], [" (valeur au demarrage : ", " (boot value: "], [" profil(s) en mode complain", " profile(s) in complain mode"], [" (aucun pour un programme installe)", " (none for an installed program)"], [" (pour des programmes installes :", " (for installed programs:"], [" sans chemin determine", " without a resolved path"], ["0 profil en mode complain, ", "0 profiles in complain mode, "], ["(cle SSH)", "(SSH key)"], ["conteneur (", "container ("], [") : releve du noyau, du demarrage ou du materiel de l'hote, a auditer sur l'hote", "): belongs to the host's kernel, boot chain or hardware, to audit on the host"], ["IPv6 desactive dans l'espace reseau du conteneur", "IPv6 disabled in the container's network namespace"], ["Aucun compte local actif ; comptes de l'annuaire a revoir (NSS : ", "No active local account; directory accounts to review (NSS: "], ["Aucun compte utilisateur local actif", "No active local user account"]];
  FINDINGS_EN.sort(function (a, b) { return b[0].length - a[0].length; });

  var LANG = "fr";
  try {
    var qs = (location.search.match(/[?&]lang=(fr|en)\b/) || [])[1];
    var saved = null; try { saved = localStorage.getItem("anssi-audit-lang"); } catch (e) {}
    LANG = qs || saved || (/^fr\b/i.test(navigator.language || "fr") ? "fr" : "en");
  } catch (e) {}
  if (!I18N[LANG]) LANG = "fr";
  function T(k) { var v = I18N[LANG][k]; return v === undefined ? I18N.fr[k] : v; }
  function LNAME(L) { return T("LNAME")[L] || "?"; }
  function SLABEL(s) { return T("SLABEL")[s] || s; }
  function SDESC(s) { return T("SDESC")[s] || ""; }
  function EN(r) { return LANG === "en" && r.i18n && r.i18n.en ? r.i18n.en : null; }
  function X(r, k) { var e = EN(r); return e && e[k] ? e[k] : r[k]; }
  function GD(r) { var e = EN(r); return e && e.guide && e.guide.recommendation ? e.guide : (r.guide || {}); }
  function TF(s) {
    if (LANG !== "en" || !s) return s;
    FINDINGS_EN.forEach(function (p) { if (s.indexOf(p[0]) >= 0) s = s.split(p[0]).join(p[1]); });
    return s;
  }

  var app = document.getElementById("app");
  var state = { levels: { M: true, I: true, R: true, E: true }, statuses: {}, q: "", scope: true };
  STATUSES.forEach(function (s) { state.statuses[s] = true; });
  var data = null;

  function el(tag, attrs, kids) {
    var e = document.createElement(tag);
    if (attrs) for (var k in attrs) {
      if (k === "class") e.className = attrs[k];
      else if (k === "text") e.textContent = attrs[k];
      else if (k.slice(0, 2) === "on") e.addEventListener(k.slice(2), attrs[k]);
      else if (attrs[k] !== null && attrs[k] !== undefined) e.setAttribute(k, attrs[k]);
    }
    (kids || []).forEach(function (c) { if (c === null || c === undefined || c === false) return; e.appendChild(typeof c === "string" ? document.createTextNode(c) : c); });
    return e;
  }
  function mire(level, lg) {
    var n = LNUM[level] || 0;
    return el("span", { "class": "mire" + (lg ? " lg" : ""), title: T("mireTip")(LNAME(level)) }, LEVELS.map(function (L, i) {
      return el("i", { "class": i < n ? "on-" + L : "", text: L });
    }));
  }
  function pill(st) { return el("span", { "class": "pill s-" + st, text: SLABEL(st), title: SDESC(st) }); }
  function fmtDate(s) { var d = new Date((s || "").replace(/([+-]\d\d)(\d\d)$/, "$1:$2")); return isNaN(d) ? s : d.toLocaleString(T("locale"), { dateStyle: "long", timeStyle: "short" }); }

  // Guide text: paragraphs, bullets "• " / "    ◦ ", code blocks "| "
  function richText(txt, cls) {
    var box = el("div", { "class": cls || "prose" });
    if (!txt) return box;
    var lines = txt.split("\n"), i = 0;
    while (i < lines.length) {
      var l = lines[i];
      if (l.indexOf("| ") === 0 || l === "|") {
        var pre = el("pre", { "class": "cfg" });
        while (i < lines.length && (lines[i].indexOf("| ") === 0 || lines[i] === "|")) {
          var t = lines[i].slice(2);
          pre.appendChild(/^\s*#/.test(t) ? el("span", { "class": "cm", text: t }) : document.createTextNode(t));
          pre.appendChild(document.createTextNode("\n")); i++;
        }
        box.appendChild(pre); continue;
      }
      if (/^• /.test(l)) {
        var ul = el("ul"), last = null;
        while (i < lines.length && (/^• /.test(lines[i]) || /^ {4}◦ /.test(lines[i]))) {
          if (/^• /.test(lines[i])) { last = el("li", { text: lines[i].slice(2) }); ul.appendChild(last); }
          else { var sub = last && last.lastChild && last.lastChild.tagName === "UL" ? last.lastChild : null;
                 if (!sub) { sub = el("ul"); (last || ul).appendChild(sub); } sub.appendChild(el("li", { text: lines[i].replace(/^ {4}◦ /, "") })); }
          i++;
        }
        box.appendChild(ul); continue;
      }
      box.appendChild(el("p", { text: l })); i++;
    }
    return box;
  }

  // Findings: "header : a, b (attendu x), c" -> list
  function findingsList(r) {
    var wrap = el("div", { "class": "result s-" + r.status });
    wrap.appendChild(el("div", {}, [pill(r.status), " ", el("span", { text: SDESC(r.status), "class": "sub" })]));
    var f = r.findings && r.findings.length ? r.findings : (r.details ? [r.details] : []);
    if (!f.length) return wrap;
    var ul = el("ul");
    f.forEach(function (x0) {
      var x = TF(x0);
      var k = x.indexOf(" : "), sep = 3, li = el("li");
      if (k < 0 && LANG === "en") { k = x.indexOf(": "); sep = 2; }
      if (k < 0) { var k2 = x.indexOf(" :/"); if (k2 >= 0) { k = k2; sep = 3; } }
      if (k > 0) {
        var h = x.slice(0, k), rest = x.slice(k + sep).replace(/^\s+/, "");
        if (x.charAt(k + sep - 1) === "/") rest = x.slice(k + sep - 1);
        var items = rest.split(/, (?![^()]*\))/);
        if (items.length === 1) {
          var toks = rest.trim().split(/\s+/);
          if (toks.length > 1 && toks.every(function (t) { return t.charAt(0) === "/"; })) items = toks;
        }
        if (items.length > 1) {
          li.appendChild(el("span", { text: h + " (" + items.length + ")" + (LANG === "en" ? ":" : " :") }));
          var sub = el("ul");
          items.forEach(function (it) { sub.appendChild(el("li", { "class": "mono", text: it })); });
          li.appendChild(sub);
        } else li.appendChild(el("span", { text: x }));
      } else li.appendChild(el("span", { text: x }));
      ul.appendChild(li);
    });
    wrap.appendChild(ul);
    return wrap;
  }

  function codeBlock(title, b, open) {
    var pre = el("pre");
    (b.source || "").split("\n").forEach(function (t, i) {
      var sp = el("span", { "class": "l", "data-n": String(b.start + i) });
      var m = t.match(/^(\s*)(#.*)$/);
      if (m) { sp.appendChild(document.createTextNode(m[1])); sp.appendChild(el("span", { "class": "cm", text: m[2] })); }
      else {
        var parts = t.split(/\b(if|then|elif|else|fi|for|do|done|case|esac|while|in|AnssiEnd|AnssiBegin)\b/);
        parts.forEach(function (p, j) { sp.appendChild(j % 2 ? el("span", { "class": "kw", text: p }) : document.createTextNode(p)); });
      }
      pre.appendChild(sp);
    });
    var d = el("details", { "class": "code" }, [el("summary", {}, [title + " ", el("span", { "class": "mono", text: T("codeLines")(data.script_file || "BP028_checker.sh", b.start, b.end) })]), pre]);
    if (open) d.open = true;
    return d;
  }

  function itemBody(r) {
    var body = el("div", { "class": "body" });
    body.appendChild(findingsList(r));
    var g = GD(r);
    if (g.recommendation) {
      body.appendChild(el("h4", {}, [T("hGuide"), el("span", { "class": "src", text: T("hGuideSrc")(g.section || "?", g.section_title || "") })]));
      var gb = el("div", { "class": "guide" }, [el("div", { "class": "gt", text: r.id + " · " + (g.title || r.title) })]);
      gb.appendChild(richText(g.recommendation));
      (g.notes || []).forEach(function (n) {
        var nb = el("div", { "class": "note " + n.type.split(" ")[0] }, [el("b", { text: T("NOTE")[n.type] || n.type })]);
        nb.appendChild(richText(n.text));
        gb.appendChild(nb);
      });
      body.appendChild(gb);
    }
    if (X(r, "rationale")) { body.appendChild(el("h4", { text: T("hWhy") })); body.appendChild(richText(X(r, "rationale"))); }
    var c = r.code || {};
    if (X(r, "verification") || (c.blocks && c.blocks.length)) {
      body.appendChild(el("h4", { text: T("hCheck") }));
      if (X(r, "verification")) body.appendChild(richText(X(r, "verification")));
      (c.blocks || []).forEach(function (b, i) { body.appendChild(codeBlock(i === 0 && c.blocks.length === 1 ? T("codeMain") : T("blockLabel")(b.label), b, false)); });
      var subs = el("div", { "class": "sub-code" });
      (c.helpers || []).forEach(function (h) { var hb = (data.code_helpers || {})[h]; if (hb) subs.appendChild(codeBlock(T("codeFn")(h), hb)); });
      (c.data || []).forEach(function (d) { var db = (data.code_data || {})[d]; if (db) subs.appendChild(codeBlock(T("codeData")(db.vars.split(" ").join(", ")), db)); });
      if (subs.childNodes.length) body.appendChild(subs);
    }
    if (X(r, "remediation")) { body.appendChild(el("h4", { text: T("hFix") })); body.appendChild(richText(X(r, "remediation"))); }
    if (X(r, "remarks")) { body.appendChild(el("h4", { text: T("hRemarks") })); body.appendChild(richText(X(r, "remarks"))); }
    var gname = LANG === "en" && EN(r) ? (data.guide_en || "ANSSI-BP-028-EN v2.0") : (data.guide || "ANSSI-BP-028 v2.0");
    body.appendChild(el("div", { "class": "foot", text: T("foot")(gname) }));
    return body;
  }

  function levelStats(L) { return (data.levels || {})[L] || {}; }

  function staticTexts() {
    document.documentElement.lang = LANG;
    var set = function (id, txt, tip) { var e = document.getElementById(id); if (!e) return; if (txt !== null) e.textContent = txt; if (tip) e.title = tip; };
    set("brandT", T("brand")); set("brandS", T("brandSub"));
    set("openBtn", T("open"), T("openTip")); set("themeBtn", T("theme"), T("themeTip")); set("drop", T("drop"));
    var lg = document.getElementById("langSw"); if (lg) lg.title = T("langTip");
    document.querySelectorAll("#langSw button").forEach(function (b) { b.setAttribute("aria-pressed", String(b.getAttribute("data-lang") === LANG)); });
  }

  function render() {
    app.textContent = "";
    staticTexts();
    var res = data.results || [];
    var target = data.target_level || "I";
    var ach = data.achieved_level;
    document.title = T("docTitle")(data.host || "", ach ? LNAME(ach) : "");

    if (LANG === "en" && res.length && !res.some(function (r) { return r.i18n && r.i18n.en; })) app.appendChild(el("p", { "class": "warn", text: T("noEn") }));
    app.appendChild(el("p", { "class": "meta" }, [
      el("span", {}, [T("host") + " ", el("b", { text: data.host || "?" })]),
      el("span", {}, [T("os") + " ", el("b", { text: data.os || "?" })]),
      el("span", {}, [T("kernel") + " ", el("b", { text: data.kernel || "?" })]),
      el("span", {}, [T("date") + " ", el("b", { text: fmtDate(data.date) })]),
      el("span", {}, [T("rights") + " ", el("b", { text: data.root ? "root" : T("rootNo") })]),
      data.container ? el("span", {}, [T("container") + " ", el("b", { text: data.container })]) : null,
      el("span", {}, [T("tool") + " ", el("b", { text: (data.tool || "BP028_checker.sh") + " " + (data.version || "") })])
    ]));

    if (data.container) app.appendChild(el("p", { "class": "warn", text: T("containerNote")(data.container) }));

    // Summary cards
    var cards = el("div", { "class": "cards" });
    var c1 = el("div", { "class": "card" }, [el("h3", { text: T("cAch") })]);
    var m1 = mire(ach || "", true); if (ach) m1.classList.add("reached");
    c1.appendChild(el("div", { "class": "big" }, [m1, " ", el("span", { text: data.partial_audit ? T("notComputed") : (ach ? LNAME(ach) : T("none")) })]));
    c1.appendChild(el("div", { "class": "sub", text: data.partial_audit ? T("partialAudit") : (ach ? T("achYes")(ach) : T("achNo")(countGaps("M"))) }));
    cards.appendChild(c1);
    var tst = levelCumul(target);
    var c2 = el("div", { "class": "card" }, [el("h3", { text: T("cTarget") })]);
    c2.appendChild(el("div", { "class": "big" }, [mire(target, true), " " + LNAME(target), el("span", { "class": "verdict " + (data.target_reached ? "yes" : "no"), text: data.target_reached ? T("reached") : T("notReached") })]));
    c2.appendChild(el("div", { "class": "sub", text: T("targetSub")(tst.ok, tst.ok + tst.bad, target, data.target_cumulative_score != null ? data.target_cumulative_score : 0) }));
    var b2 = el("div", { "class": "bar" }); b2.appendChild(el("span", { "class": "c-OK", style: "width:" + (data.target_cumulative_score || 0) + "%" })); c2.appendChild(b2);
    cards.appendChild(c2);
    var c3 = el("div", { "class": "card" }, [el("h3", { text: T("cTodo")(target) })]);
    c3.appendChild(el("div", { "class": "big", text: T("gapsN")(countGaps(target)) }));
    c3.appendChild(el("div", { "class": "sub" }, [
      el("div", { text: T("manualN")(data.target_manual_checks || 0) }),
      el("div", { text: T("skippedN")(data.target_skipped_checks || 0) }),
      el("div", { text: T("excl")((data.options && data.options.exclude && data.options.exclude.length) ? data.options.exclude.join(", ") : "") })
    ]));
    cards.appendChild(c3);
    app.appendChild(cards);

    // Per-level table
    var sec = el("section", { "class": "box" }, [el("h2", { text: T("synth") })]);
    var tbl = el("table", { "class": "lv" });
    tbl.appendChild(el("tr", {}, [el("th", { text: T("thLevel") })].concat(STATUSES.map(function (s) { return el("th", { text: SLABEL(s), title: SDESC(s) }); })).concat([el("th", { text: T("thScore") }), el("th", { text: T("thCumul") })])));
    var keys = { OK: "ok", FAIL: "fail", PARTIAL: "partial", MANUAL: "manual", NA: "na", SKIPPED: "skipped", EXCLUDED: "excluded" };
    LEVELS.forEach(function (L) {
      var s = levelStats(L);
      var tags = [];
      if (L === target) tags.push(el("span", { "class": "tag t", text: T("tagTarget") }));
      if (s.reached) tags.push(el("span", { "class": "tag r", text: T("tagReached") }));
      var tr = el("tr", { "class": L === target ? "target" : "" }, [el("td", {}, [el("div", { "class": "lvname" }, [el("span", { "class": "lvbadge", style: "background:var(--lvl-" + L + ")", text: L }), el("div", {}, [el("b", {}, [LNAME(L)].concat(tags)), el("small", { text: T("LDESC")[L], title: T("LDESCSRC") })])])])]);
      STATUSES.forEach(function (st) { tr.appendChild(el("td", { "class": "n", text: String(s[keys[st]] || 0) })); });
      var auto = (s.ok || 0) + (s.fail || 0) + (s.partial || 0);
      var tot = 0; STATUSES.forEach(function (st) { tot += s[keys[st]] || 0; });
      var bar = el("div", { "class": "bar", title: T("barTip")(tot) });
      STATUSES.forEach(function (st) { var v = s[keys[st]] || 0; if (v) bar.appendChild(el("span", { "class": "c-" + st, style: "width:" + (100 * v / tot) + "%", title: SLABEL(st) + " : " + v })); });
      tr.appendChild(el("td", { "class": "score" }, [el("b", { text: auto ? s.score + " %" : "—" }), bar]));
      tr.appendChild(el("td", { "class": "n", text: (s.cumulative_score != null ? s.cumulative_score : 0) + " %" }));
      tbl.appendChild(tr);
    });
    sec.appendChild(tbl);
    sec.appendChild(el("div", { "class": "srcnote", text: T("LDESCSRC") + (LANG === "en" ? " (ANSSI, Open Licence v2.0). The guide names the levels M, I, E, H; this report uses M, I, R, E as in the French edition." : " (ANSSI, Licence Ouverte v2.0).") }));
    var lg = el("div", { "class": "legend" });
    STATUSES.forEach(function (st) { lg.appendChild(el("span", { title: SDESC(st) }, [el("i", { "class": "c-" + st }), SLABEL(st)])); });
    sec.appendChild(lg);
    sec.appendChild(el("details", { "class": "how" }, [el("summary", { text: T("how") }), el("div", { "class": "cols" }, [
      el("div", {}, [el("p", { text: T("how1") }), el("p", { text: T("how2") }), el("p", { text: T("how3") })]),
      el("dl", {}, [].concat.apply([], STATUSES.map(function (st) { return [el("dt", {}, [pill(st)]), el("dd", { text: SDESC(st) })]; })))
    ])]));
    app.appendChild(sec);

    // Priority deviations
    var gaps = res.filter(function (r) { return (r.status === "FAIL" || r.status === "PARTIAL") && LNUM[r.level] <= LNUM[target]; })
      .sort(function (a, b) { return LNUM[a.level] - LNUM[b.level] || parseInt(a.id.slice(1), 10) - parseInt(b.id.slice(1), 10); });
    if (gaps.length) {
      var gs = el("section", { "class": "box" }, [el("h2", { text: T("gapsTitle")(LNAME(target)) })]);
      var ul = el("ul", { "class": "gaps" });
      gaps.forEach(function (r) { ul.appendChild(el("li", {}, [mire(r.level), el("a", { href: "#" + r.id, onclick: function (e) { e.preventDefault(); openItem(r.id); } }, [el("span", { "class": "id", text: r.id + " " }), GD(r).title || r.title]), pill(r.status)])); });
      gs.appendChild(ul);
      app.appendChild(gs);
    }

    // Toolbar
    var tb = el("div", { "class": "toolbar" });
    var search = el("input", { type: "search", placeholder: T("search"), "aria-label": T("searchLbl"), value: state.q });
    search.addEventListener("input", function () { state.q = search.value; applyFilters(); });
    tb.appendChild(search);
    var gl = el("div", { "class": "grp" });
    LEVELS.forEach(function (L) {
      var n = res.filter(function (r) { return r.level === L; }).length;
      var b = el("button", { "class": "chip", type: "button", "aria-pressed": String(state.levels[L]), title: T("levelTip")(LNAME(L)) }, [el("span", { "class": "dot", style: "background:var(--lvl-" + L + ")" }), L, el("span", { "class": "cnt", text: String(n) })]);
      b.addEventListener("click", function () { state.levels[L] = !state.levels[L]; b.setAttribute("aria-pressed", String(state.levels[L])); applyFilters(); });
      gl.appendChild(b);
    });
    tb.appendChild(gl);
    var gst = el("div", { "class": "grp" });
    STATUSES.forEach(function (st) {
      var n = res.filter(function (r) { return r.status === st; }).length; if (!n) return;
      var b = el("button", { "class": "chip", type: "button", "aria-pressed": String(state.statuses[st]), title: SDESC(st) }, [el("span", { "class": "dot c-" + st }), SLABEL(st), el("span", { "class": "cnt", text: String(n) })]);
      b.addEventListener("click", function () { state.statuses[st] = !state.statuses[st]; b.setAttribute("aria-pressed", String(state.statuses[st])); applyFilters(); });
      gst.appendChild(b);
    });
    tb.appendChild(gst);
    var gb = el("div", { "class": "grp" });
    var scopeB = el("button", { "class": "chip", type: "button", "aria-pressed": String(state.scope), title: T("scopeTip") }, [T("scope")]);
    scopeB.addEventListener("click", function () { state.scope = !state.scope; scopeB.setAttribute("aria-pressed", String(state.scope)); applyFilters(); });
    gb.appendChild(scopeB);
    gb.appendChild(el("button", { "class": "btn", type: "button", text: T("expand"), onclick: function () { toggleAll(true); } }));
    gb.appendChild(el("button", { "class": "btn", type: "button", text: T("collapse"), onclick: function () { toggleAll(false); } }));
    tb.appendChild(gb);
    app.appendChild(tb);
    app.appendChild(el("div", { "class": "count", id: "count" }));

    // List by chapter
    var list = el("div", { id: "list" });
    var chap = null;
    res.slice().sort(function (a, b) { return parseInt(a.id.slice(1), 10) - parseInt(b.id.slice(1), 10); }).forEach(function (r) {
      var ch = X(r, "chapter") || "";
      if (ch !== chap) { chap = ch; list.appendChild(el("h2", { "class": "chap", "data-chap": ch, text: ch })); }
      var g = GD(r), e = (r.i18n && r.i18n.en) || {}, ge = e.guide || {}, gf = r.guide || {};
      var d = el("details", { "class": "item" + (LNUM[r.level] > LNUM[target] ? " beyond" : ""), id: r.id, "data-level": r.level, "data-status": r.status, "data-chap": ch });
      // Search in both languages
      d._search = [r.id, r.title, gf.title, gf.recommendation, r.details, TF(r.details), r.rationale, r.verification, r.remediation, r.remarks, gf.section,
                   ge.title, ge.recommendation, e.rationale, e.verification, e.remediation, e.remarks].join(" ").toLowerCase();
      var sm = el("summary", {}, [
        mire(r.level),
        el("span", { "class": "id", text: r.id }),
        el("span", { "class": "tt" }, [el("span", { text: g.title || r.title }), el("small", { text: "§" + (g.section || "?") + " " + (g.section_title || "") + (LNUM[r.level] > LNUM[target] ? T("beyond") : "") + (r.details && r.status !== "OK" ? " · " + TF(r.details) : "") })]),
        pill(r.status),
        el("span", { "class": "chev", text: "›" })
      ]);
      d.appendChild(sm);
      d.addEventListener("toggle", function () {
        if (d.open && !d._built) { d.appendChild(itemBody(r)); d._built = true; }
        if (d.open && history.replaceState) history.replaceState(null, "", location.pathname + location.search + "#" + r.id);
      });
      list.appendChild(d);
    });
    app.appendChild(list);
    applyFilters();

    var ft = document.getElementById("foot");
    ft.textContent = T("footer")((data.tool || "BP028_checker.sh") + " " + (data.version || ""), LANG === "en" ? (data.guide_en || "ANSSI-BP-028-EN v2.0") : (data.guide || "ANSSI-BP-028 v2.0"));
  }

  function levelCumul(target) {
    var ok = 0, bad = 0;
    (data.results || []).forEach(function (r) { if (LNUM[r.level] <= LNUM[target]) { if (r.status === "OK") ok++; if (r.status === "FAIL" || r.status === "PARTIAL") bad++; } });
    return { ok: ok, bad: bad };
  }
  function countGaps(L) { return (data.results || []).filter(function (r) { return (r.status === "FAIL" || r.status === "PARTIAL") && LNUM[r.level] <= LNUM[L]; }).length; }

  function applyFilters() {
    var q = state.q.trim().toLowerCase(), shown = 0, total = 0, target = data.target_level || "I";
    var chapSeen = {};
    document.querySelectorAll("details.item").forEach(function (d) {
      total++;
      var L = d.getAttribute("data-level"), st = d.getAttribute("data-status");
      var ok = state.levels[L] && state.statuses[st] && (!state.scope || LNUM[L] <= LNUM[target]);
      if (ok && q) ok = q.split(/\s+/).every(function (w) { return d._search.indexOf(w) >= 0; });
      d.classList.toggle("hidden", !ok);
      if (ok) { shown++; chapSeen[d.getAttribute("data-chap")] = 1; }
    });
    document.querySelectorAll("h2.chap").forEach(function (h) { h.classList.toggle("hidden", !chapSeen[h.getAttribute("data-chap")]); });
    var c = document.getElementById("count"); if (c) c.textContent = T("count")(shown, total);
  }
  function toggleAll(open) { document.querySelectorAll("details.item:not(.hidden)").forEach(function (d) { d.open = open; }); }
  function openItem(id) {
    var d = document.getElementById(id); if (!d) return;
    if (d.classList.contains("hidden")) { STATUSES.forEach(function (s) { state.statuses[s] = true; }); LEVELS.forEach(function (L) { state.levels[L] = true; }); state.scope = false; state.q = ""; render(); d = document.getElementById(id); }
    d.open = true; d.scrollIntoView({ behavior: "smooth", block: "start" });
  }
  function setLang(l) {
    if (!I18N[l] || l === LANG) return;
    LANG = l;
    try { localStorage.setItem("anssi-audit-lang", l); } catch (e) {}
    if (!data) { staticTexts(); showEmpty(); return; }
    // Keep open items and scroll position
    var open = [], y = window.scrollY;
    document.querySelectorAll("details.item[open]").forEach(function (d) { open.push(d.id); });
    render();
    open.forEach(function (id) { var d = document.getElementById(id); if (d) d.open = true; });
    window.scrollTo(0, y);
  }

  function load(obj) {
    if (!obj || !obj.results) { alert(T("badFile")); return; }
    data = obj; render();
    var h = decodeURIComponent((location.hash || "").slice(1));
    if (/^R\d+$/.test(h)) setTimeout(function () { openItem(h); }, 0);
  }
  function readFile(f) { var fr = new FileReader(); fr.onload = function () { try { load(JSON.parse(fr.result)); } catch (e) { alert(T("badJson") + e.message); } }; fr.readAsText(f); }
  function showEmpty() {
    app.textContent = "";
    app.appendChild(el("div", { "class": "empty" }, [el("h1", { text: T("emptyTitle") }), el("p", { text: T("emptyText") }), el("div", { "class": "zone", text: T("emptyZone") })]));
  }

  document.querySelectorAll("#langSw button").forEach(function (b) { b.addEventListener("click", function () { setLang(b.getAttribute("data-lang")); }); });
  document.getElementById("openBtn").addEventListener("click", function () { document.getElementById("fileIn").click(); });
  document.getElementById("fileIn").addEventListener("change", function (e) { if (e.target.files[0]) readFile(e.target.files[0]); });
  document.getElementById("themeBtn").addEventListener("click", function () {
    var r = document.documentElement, dark = r.getAttribute("data-theme") ? r.getAttribute("data-theme") === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
    r.setAttribute("data-theme", dark ? "light" : "dark");
  });
  var drop = document.getElementById("drop"), depth = 0;
  window.addEventListener("dragenter", function (e) { e.preventDefault(); depth++; drop.classList.add("on"); });
  window.addEventListener("dragleave", function () { if (--depth <= 0) { depth = 0; drop.classList.remove("on"); } });
  window.addEventListener("dragover", function (e) { e.preventDefault(); });
  window.addEventListener("drop", function (e) { e.preventDefault(); depth = 0; drop.classList.remove("on"); if (e.dataTransfer.files[0]) readFile(e.dataTransfer.files[0]); });
  window.addEventListener("hashchange", function () { var h = location.hash.slice(1); if (/^R\d+$/.test(h)) openItem(h); });
  // Always print in the light theme
  var themeBeforePrint = null;
  window.addEventListener("beforeprint", function () { themeBeforePrint = document.documentElement.getAttribute("data-theme"); document.documentElement.setAttribute("data-theme", "light"); });
  window.addEventListener("afterprint", function () { if (themeBeforePrint) document.documentElement.setAttribute("data-theme", themeBeforePrint); });
  window.addEventListener("beforeprint", function () { document.querySelectorAll("details.item:not(.hidden)").forEach(function (d) { d._wasOpen = d.open; d.open = true; }); });
  window.addEventListener("afterprint", function () { document.querySelectorAll("details.item").forEach(function (d) { if (d._wasOpen === false) d.open = false; }); });

  staticTexts();
  var raw = document.getElementById("anssi-data").textContent.trim();
  if (raw && raw.charAt(0) === "{") { try { load(JSON.parse(raw)); return; } catch (e) { console.error(e); } }
  showEmpty();
})();
</script>
</body>
</html>
#__ANSSI_HTML_END__
__ANSSI_TAIL__
