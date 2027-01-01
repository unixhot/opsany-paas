#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Log Clean Script
#               Truncate PaaS / SaaS runtime logs. Files are truncated in place,
#               nothing is deleted and no container is restarted.
#
# Usage:
#   ./opsany-log-clean.sh all           Clean everything: PaaS components + all SaaS
#   ./opsany-log-clean.sh paas          Clean PaaS components only
#                                       (paas/login/esb/appengine/websocket/proxy/st2/mcp-server)
#   ./opsany-log-clean.sh saas          Clean all SaaS
#   ./opsany-log-clean.sh <app_code>    Clean one SaaS, e.g. cmdb / workbench / monitor
#   ./opsany-log-clean.sh list          Show log directories and sizes, change nothing
#
# Options:
#   -n, --dry-run   Show what would be cleaned, change nothing
#   -y, --yes       Skip the confirmation prompt
#   -h, --help      Show this help
#
# Notes:
#   - Log directory is ${INSTALL_PATH}/logs (INSTALL_PATH comes from install.config),
#     which is mounted as /opt/opsany/logs inside the containers, so cleaning does not
#     need any container restart.
#   - Files are truncated instead of removed: processes holding the file handle keep
#     writing to the same inode, and rotated files (*.log.1, *.log.2 ...) are cleaned too.
#   - PaaS component logs = top-level *.log plus proxy / st2 / websocket / opsany-mcp-server.
#     Every other sub-directory is treated as a SaaS whose name is its app_code, so newly
#     installed SaaS need no change to this script.
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="opsany-log-clean.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"

# Sub-directories under logs/ that belong to PaaS, not to any SaaS
PAAS_LOG_DIRS="proxy st2 websocket opsany-mcp-server"

# Runtime flags
DRY_RUN=0
ASSUME_YES=0
TOTAL_FILES=0
TOTAL_BYTES=0

# Shell Log Record
shell_log(){
    # Show green
    LOG_INFO=$1
    echo -e "\033[32m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_warning_log(){
    # Show yellow
    LOG_INFO=$1
    echo -e "\033[33m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_error_log(){
    # Show red
    LOG_INFO=$1
    echo -e "\033[31m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# File size in bytes (GNU stat first, fall back to wc for BSD/macOS)
file_size(){
    stat -c %s "$1" 2>/dev/null || wc -c < "$1" 2>/dev/null || echo 0
}

# Bytes to human readable size
human_size(){
    awk -v b="${1:-0}" 'BEGIN{
        split("B KB MB GB TB", u, " ");
        i = 1;
        while (b >= 1024 && i < 5) { b /= 1024; i++; }
        printf "%.1f%s", b, u[i];
    }'
}

usage(){
    cat <<EOF
OpsAny Log Clean Script

Usage:
  ${SHELL_NAME} all           Clean everything: PaaS components + all SaaS
  ${SHELL_NAME} paas          Clean PaaS components only:
                              paas / login / esb / appengine / websocket / proxy / st2 / mcp-server
  ${SHELL_NAME} saas          Clean all SaaS
  ${SHELL_NAME} <app_code>    Clean one SaaS, e.g. cmdb / workbench / monitor
  ${SHELL_NAME} list          Show log directories and sizes, change nothing

Options:
  -n, --dry-run   Show what would be cleaned, change nothing
  -y, --yes       Skip the confirmation prompt
  -h, --help      Show this help

Examples:
  ${SHELL_NAME} list                  # see current logs and sizes first
  ${SHELL_NAME} paas -n               # dry run: what would be cleaned for PaaS
  ${SHELL_NAME} paas                  # clean PaaS logs (asks for confirmation)
  ${SHELL_NAME} cmdb -y               # clean cmdb logs without confirmation
  ${SHELL_NAME} all -y                # clean everything
EOF
}

# Is the directory name a PaaS component?
is_paas_dir(){
    case " ${PAAS_LOG_DIRS} " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

# Resolve log directory: install.config in current directory first, then INSTALL_PATH
check_env(){
    if [ -f ./install.config ]; then
        grep '^[A-Z]' install.config > install.env
        source ./install.env
        rm -f install.env
    fi

    LOG_PATH="${INSTALL_PATH:-/opt/opsany}/logs"

    if [ ! -d "${LOG_PATH}" ]; then
        shell_error_log "Log directory not found: ${LOG_PATH}"
        shell_warning_log "Please run this script in \${INSTALL_PATH}/install, or export INSTALL_PATH first"
        exit 1
    fi

    if [ "$(id -u)" -ne 0 ]; then
        shell_warning_log "Not running as root, some log files may not be writable"
    fi
}

# Truncate one file, keeping the inode so running processes keep writing
clean_file(){
    local file="$1"
    local size=0

    [ -f "${file}" ] || return 0
    # Never follow symbolic links, we do not want to truncate the link target
    [ -L "${file}" ] && return 0

    size=$(file_size "${file}")

    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '    %-56s %8s\n' "${file#${LOG_PATH}/}" "$(human_size ${size})"
        TOTAL_FILES=$(( TOTAL_FILES + 1 ))
        TOTAL_BYTES=$(( TOTAL_BYTES + size ))
        return 0
    fi

    if truncate -s 0 "${file}" 2>/dev/null || : > "${file}" 2>/dev/null; then
        TOTAL_FILES=$(( TOTAL_FILES + 1 ))
        TOTAL_BYTES=$(( TOTAL_BYTES + size ))
    else
        shell_warning_log "Permission denied, cannot clean: ${file} (run as root)"
    fi
}

# Clean every log file under a directory (3 levels deep is far enough for logs)
clean_dir(){
    local dir="$1"

    [ -d "${dir}" ] || return 0

    while IFS= read -r f; do
        clean_file "${f}"
    done < <(find "${dir}" -maxdepth 3 -type f 2>/dev/null | sort)
}

# PaaS components: top-level *.log (including rotated *.log.1) plus component dirs
do_paas(){
    shell_log "Cleaning PaaS component logs: top-level *.log (*.log.N) + ${PAAS_LOG_DIRS}"

    # Match '*.log*' on purpose: paas_websocket.log.1 ... .10 are often bigger than the active file
    while IFS= read -r f; do
        clean_file "${f}"
    done < <(find "${LOG_PATH}" -maxdepth 1 -type f -name '*.log*' 2>/dev/null | sort)

    for d in ${PAAS_LOG_DIRS}; do
        if [ -d "${LOG_PATH}/${d}" ]; then
            clean_dir "${LOG_PATH}/${d}"
        fi
    done
}

# All SaaS: every directory under logs/ except PaaS components
do_all_saas(){
    local count=0
    local dir name

    shell_log "Cleaning logs of all SaaS"

    for dir in "${LOG_PATH}"/*/; do
        [ -d "${dir}" ] || continue
        name=$(basename "${dir}")
        is_paas_dir "${name}" && continue
        count=$(( count + 1 ))
        clean_dir "${dir}"
    done

    if [ "${count}" -eq 0 ]; then
        shell_warning_log "No SaaS log directory found"
    else
        shell_log "SaaS log directories processed: ${count}"
    fi
}

# One SaaS
do_saas_one(){
    local code="$1"

    if is_paas_dir "${code}"; then
        shell_error_log "[${code}] is a PaaS component directory, use: ${SHELL_NAME} paas"
        return 1
    fi

    if [ ! -d "${LOG_PATH}/${code}" ]; then
        shell_error_log "SaaS log directory not found: ${LOG_PATH}/${code}"
        local dirs=""
        for d in "${LOG_PATH}"/*/; do
            [ -d "${d}" ] || continue
            dirs="${dirs}$(basename "${d}") "
        done
        shell_warning_log "Available directories: ${dirs}"
        return 1
    fi

    shell_log "Cleaning logs of SaaS [${code}]"
    clean_dir "${LOG_PATH}/${code}"
}

# List only, change nothing
do_list(){
    local dir name total=0 f

    shell_log "Log directory: ${LOG_PATH}"

    echo ""
    echo "== PaaS components =="
    # Biggest first: rotated *.log.N files are usually the main disk usage
    for f in $(find "${LOG_PATH}" -maxdepth 1 -type f -name '*.log*' 2>/dev/null); do
        printf '%s\t%s\n' "$(file_size "$f")" "$(basename "$f")"
    done | sort -rn | while IFS="$(printf '\t')" read -r size base; do
        printf '  %-56s %8s\n' "${base}" "$(human_size "${size}")"
    done
    for d in ${PAAS_LOG_DIRS}; do
        [ -d "${LOG_PATH}/${d}" ] || continue
        printf '  %-56s %8s\n' "${d}/" "$(du -sh "${LOG_PATH}/${d}" 2>/dev/null | awk '{print $1}')"
    done

    echo ""
    echo "== SaaS =="
    for dir in "${LOG_PATH}"/*/; do
        [ -d "${dir}" ] || continue
        name=$(basename "${dir}")
        is_paas_dir "${name}" && continue
        total=$(( total + 1 ))
        printf '  %-56s %8s\n' "${name}/" "$(du -sh "${dir}" 2>/dev/null | awk '{print $1}')"
    done
    [ "${total}" -eq 0 ] && echo "  (no SaaS log directory)"

    echo ""
    echo "Total size: $(du -sh "${LOG_PATH}" 2>/dev/null | awk '{print $1}')"
}

# Confirmation prompt
confirm(){
    local answer

    [ "${ASSUME_YES}" -eq 1 ] && return 0
    [ "${DRY_RUN}" -eq 1 ] && return 0

    if [ ! -t 0 ]; then
        shell_error_log "Not an interactive terminal, use -y/--yes to confirm"
        exit 1
    fi

    printf "\033[33mClean logs for target [%s]? [y/N] \033[0m" "$1"
    read -r answer
    case "${answer}" in
        y|Y|yes|YES) return 0 ;;
        *) shell_warning_log "Cancelled, nothing changed"; exit 1 ;;
    esac
}

# Summary
summary(){
    if [ "${DRY_RUN}" -eq 1 ]; then
        shell_log "Dry run finished (nothing changed): ${TOTAL_FILES} file(s), about $(human_size ${TOTAL_BYTES}) would be cleaned"
    else
        shell_log "Done: ${TOTAL_FILES} file(s) cleaned, about $(human_size ${TOTAL_BYTES}) released"
    fi
}

main(){
    local target=""

    while [ $# -gt 0 ]; do
        case "$1" in
            -n|--dry-run) DRY_RUN=1 ;;
            -y|--yes)     ASSUME_YES=1 ;;
            -h|--help)    usage; exit 0 ;;
            -*)           shell_error_log "Unknown option: $1"; usage; exit 1 ;;
            *)            target="$1" ;;
        esac
        shift
    done

    if [ -z "${target}" ]; then
        usage
        exit 1
    fi

    check_env

    case "${target}" in
        list)
            do_list
            ;;
        all)
            confirm "all (PaaS + every SaaS)"
            do_paas
            do_all_saas
            summary
            ;;
        paas)
            confirm "PaaS components"
            do_paas
            summary
            ;;
        saas)
            confirm "all SaaS"
            do_all_saas
            summary
            ;;
        *)
            confirm "SaaS ${target}"
            do_saas_one "${target}" || exit 1
            summary
            ;;
    esac
}

main "$@"
