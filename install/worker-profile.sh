#!/bin/bash
#******************************************
# Description: OpsAny CE worker profile (memory-tiered process counts)
#
# Sourced by paas-install.sh / saas-ce-install.sh / opsany-ce-update.sh, and also
# runnable standalone:
#   ./worker-profile.sh --profile                 # print the profile for this host
#   ./worker-profile.sh --check                   # enforce the <6 GiB install gate
#   ./worker-profile.sh --apply /data/opsany/conf # render the mounted conf trees
#
# Why this exists: the containers read ini files mounted from ${INSTALL_PATH}/conf,
# NOT the ones inside the image. install/conf/ in this repo is only the baseline
# (largest) template. A single render step after every conf drop keeps the mounted
# files correct, and re-running it after an upgrade prevents them from bouncing back.
#
# The render is idempotent: every substitution matches a whole line by regex, so
# applying the same profile twice is a no-op apart from a new timestamped backup.
#******************************************

OPSANY_MIN_MEM_KB=7340032          # 7 GiB, below this OpsAny CE cannot be installed
OPSANY_RECOMMEND_MEM_KB=8388608    # 8 GiB, below this the tightest profile is used
# The 7 GiB install gate matches OPSANY_OPS_MIN_MEM_KB: on an 8G cloud host
# (7738200 kB = 7.38 GiB reported) the ops deployment leaves ~704 MiB free
# after clicking through every page (measured 2026-12-19). Below 7 GiB ops
# cannot run, so paas-install.sh must exit before laying down any containers
# instead of letting saas-ce-install.sh reject the half-finished install.

# saas-ce-install.sh action gates. Values are compared against the HOST-REPORTED
# MemTotal, not the cloud provider's advertised size: an "8G" cloud host reports
# 7556 MiB = 7.38 GiB, a "16G" host reports 15853272 kB = 15.12 GiB, i.e. roughly
# 0.92-0.95 x advertised; a "12G" host reports ~11.1 GiB.
#   ops/base : >= 7 GiB  -> covers an 8G cloud host (7.38 GiB reported)
#   all/dev  : >= 11 GiB -> covers a 12G cloud host (~11.1 GiB reported).
#              `dev` adds the dev group to an existing `ops` deployment;
#              `ops + dev = all`.
# Recalibrated 2026-12-19 from the 8G/16G dual-host 301-case regression (both
# hosts already run the P1 memory-tiered worker caps):
#   8G  (ops, p8g ): total 7556 MiB, steady used 6929 MiB, peak used 7021 MiB
#                    (min MemAvailable 535 MiB), no OOM, login 200 throughout.
#   16G (all, p16g): total 15481 MiB, steady used 10076 MiB, peak used 10342 MiB
#                    (min MemAvailable 5139 MiB), no OOM.
#   So `all` at the widest relevant profile (p16g: CE12 processes=20, esb/login
#   8 workers, 1G buffer pool) peaks at 10.10 GiB and still leaves 5.0 GiB.
#   A 12G host lands on p12g (CE12 processes=10, esb/login 5, 384M pool), i.e.
#   strictly cheaper than p16g; even pessimistically reusing the 10.10 GiB p16g
#   peak on 11.1 GiB reported leaves ~1.0 GiB of headroom, more than the 8G/ops
#   host's 0.52 GiB. The dev group measured 1.52 GiB on the 16G host.
#   Jenkins/Nexus are NOT installed by the dev branch (users install them
#   manually, ~1.54 GiB on the demo host), so they are no longer charged to the
#   hard gate; the [11,14) GiB warning below asks the user to budget for them.
# The earlier 14 GiB gate came from pre-P1 OOM data (uncapped processes=16) and
# demo-host (32G) container sizes, both of which overestimated the peak.
OPSANY_OPS_MIN_MEM_KB=7340032      # 7 GiB
OPSANY_DEV_MIN_MEM_KB=11534336     # 11 GiB (12G advertised -> ~11.1 GiB reported)

# Profile caps in kB: pick the FIRST cap >= MemTotal (ceil semantics). This absorbs
# the gap between a cloud host's advertised size and its real MemTotal, e.g. an
# "8G" host reporting 7556 MiB (7737344 kB) still lands on p8g.
OPSANY_PROFILE_CAPS="8388608:p8g 10485760:p10g 12582912:p12g 14680064:p14g 16777216:p16g 33554432:p32g 67108864:p64g"

# CE SaaS apps whose <app>-uwsgi.ini is actually mounted by saas-ce-install.sh /
# opsany-ce-update.sh. EE-only inis (apm auto event itam k8s kbase llmops log
# observe prom) are left exactly as shipped -- enterprise hosts have enough RAM.
OPSANY_CE_UWSGI_APPS="bastion cmdb cmp control deploy devops job monitor pipeline rbac repo workbench"

# Idle-worker trims applied ONLY on p8g on top of the caps above (2026-12-22):
#   - CE uWSGI cheaper / cheaper-initial: 3 (ops apps) or 4 (dev apps) -> 2
#   - Celery idle floor 2 -> 1; peak concurrency stays 6 (control), 8 (job), 2 (rest)
#   - proxy gunicorn -w 3 -> 2 (proxy celery already runs --autoscale=8,1)
# Higher tiers keep the shipped template values, so 12G/16G/32G hosts are unchanged.

# Fallbacks so this file can also run standalone (installers define these already).
if ! declare -F shell_log >/dev/null 2>&1; then
    shell_log(){ echo "INFO: $*"; }
fi
if ! declare -F shell_warning_log >/dev/null 2>&1; then
    shell_warning_log(){ echo "WARN: $*" >&2; }
fi
if ! declare -F shell_error_log >/dev/null 2>&1; then
    shell_error_log(){ echo "ERROR: $*" >&2; }
fi

opsany_memtotal_kb(){
    awk '/^MemTotal:/{print $2}' /proc/meminfo
}

opsany_worker_profile(){
    local kb="${1:-$(opsany_memtotal_kb)}" pair cap name profile="p64g"
    for pair in ${OPSANY_PROFILE_CAPS}; do
        cap="${pair%%:*}"
        name="${pair##*:}"
        if [ "${kb}" -le "${cap}" ]; then
            profile="${name}"
            break
        fi
    done
    echo "${profile}"
}

# Resolve the effective profile for this host, honouring OPSANY_WORKER_PROFILE.
opsany_worker_profile_resolve(){
    local profile
    profile=$(opsany_worker_profile "$(opsany_memtotal_kb)")
    if [ -n "${OPSANY_WORKER_PROFILE:-}" ]; then
        case "${OPSANY_WORKER_PROFILE}" in
            p8g|p10g|p12g|p14g|p16g|p32g|p64g) profile="${OPSANY_WORKER_PROFILE}" ;;
            *)
                shell_error_log "Invalid OPSANY_WORKER_PROFILE=${OPSANY_WORKER_PROFILE} (expected p8g|p10g|p12g|p14g|p16g|p32g|p64g)"
                return 1 ;;
        esac
    fi
    echo "${profile}"
}

# Celery worker args for p8g (B). Peak concurrency is unchanged; only the idle
# floor drops from 2 to 1. Returns 1 for apps without a trimmable worker line.
opsany_worker_celery_args_p8g(){
    case "$1" in
        control) echo "--autoscale=6,1" ;;
        job)     echo "--autoscale=8,1" ;;
        cmdb|cmp|monitor|rbac|workbench) echo "--autoscale=2,1" ;;
        *) return 1 ;;
    esac
}

# echo: paas esb login appengine websocket uwsgi_processes
# cheaper / cheaper-initial (3 or 4) stay at the template value except on p8g,
# where opsany_worker_uwsgi_apply trims them to 2 (A).
opsany_worker_profile_params(){
    case "$1" in
        p8g)  echo "3 3 3 2 2 6"   ;;
        p10g) echo "3 4 5 2 2 8"   ;;
        p12g) echo "4 5 5 2 3 10"  ;;
        p14g) echo "4 6 6 2 3 12"  ;;
        p16g) echo "5 8 8 2 6 20"  ;;
        p32g) echo "6 10 10 2 8 24" ;;
        p64g) echo "8 12 12 2 10 32" ;;
        *) return 1 ;;
    esac
}

# echo: buffer_pool log_buffer pool_instances redo_capacity key_buffer max_connections tmp_table heap_table
# Size literals carry M/G units, so this table is intentionally NOT matched by the
# numeric-only profile table parser in scripts/check_worker_profile.py.
# Higher tiers give InnoDB ~6% of MemTotal; p8g keeps the conservative 128M because
# the 8G host has no swap and the datasets are tiny (99.99% buffer pool hit rate).
opsany_mysql_profile_params(){
    case "$1" in
        p8g)  echo "128M 32M 1 100M 16M 512 16M 16M"   ;;
        p10g) echo "256M 32M 1 100M 16M 512 16M 16M"   ;;
        p12g) echo "384M 32M 1 256M 32M 1024 32M 32M"  ;;
        p14g) echo "512M 64M 1 256M 32M 1024 32M 32M"  ;;
        p16g) echo "1G 64M 2 512M 32M 2048 64M 64M"    ;;
        p32g) echo "2G 128M 4 1G 64M 4096 64M 64M"     ;;
        p64g) echo "4G 128M 8 2G 64M 4096 128M 128M"   ;;
        *) return 1 ;;
    esac
}

# opsany_mysql_profile_apply <conf_root> [profile] [quiet]
# Two mounted copies exist and BOTH must be rendered:
#   <root>/mysqld.cnf       -> paas-install.sh mounts to /etc/mysql/conf.d/mysqld.cnf
#   <root>/mysql/mysqld.cnf -> opsany-ce-update.sh mysql_update() mounts, and proxy-update.sh
# mysql_update() copies the repo template over the second one on every upgrade, so it
# calls this function between the copy and the docker run. Whole-line substitutions
# keep the render idempotent. A running host needs a mysql container restart.
opsany_mysql_profile_apply(){
    local root="$1" profile="${2:-}" quiet="${3:-}" mp f
    local M_POOL M_LOG M_INST M_REDO M_KEY M_CONN M_TMP M_HEAP
    [ -z "${profile}" ] && profile=$(opsany_worker_profile "$(opsany_memtotal_kb)")
    [ -n "${OPSANY_WORKER_PROFILE:-}" ] && profile="${OPSANY_WORKER_PROFILE}"
    mp=$(opsany_mysql_profile_params "${profile}") || return 1
    read -r M_POOL M_LOG M_INST M_REDO M_KEY M_CONN M_TMP M_HEAP <<< "${mp}"
    for f in "${root}/mysqld.cnf" "${root}/mysql/mysqld.cnf"; do
        [ -f "${f}" ] || continue
        sed -i -E \
            -e "s/^innodb_buffer_pool_size=.*/innodb_buffer_pool_size=${M_POOL}/" \
            -e "s/^innodb_log_buffer_size=.*/innodb_log_buffer_size=${M_LOG}/" \
            -e "s/^innodb_buffer_pool_instances=.*/innodb_buffer_pool_instances=${M_INST}/" \
            -e "s/^innodb_redo_log_capacity=.*/innodb_redo_log_capacity=${M_REDO}/" \
            -e "s/^key_buffer_size=.*/key_buffer_size=${M_KEY}/" \
            -e "s/^max_connections *=.*/max_connections = ${M_CONN}/" \
            -e "s/^tmp_table_size=.*/tmp_table_size=${M_TMP}/" \
            -e "s/^max_heap_table_size=.*/max_heap_table_size=${M_HEAP}/" \
            "${f}"
    done
    if [ "${quiet}" != "quiet" ]; then
        shell_log "MySQL profile ${profile}: buffer_pool=${M_POOL} log_buffer=${M_LOG} key_buffer=${M_KEY} max_connections=${M_CONN} tmp_table=${M_TMP}"
        shell_warning_log "MySQL config rendered for ${profile}; opsany-base-mysql reads it on startup. Only an already-running host needs a container restart (the mysql upgrade branch rebuilds it automatically)."
    fi
}

check_memory(){
    local kb mib
    kb=$(opsany_memtotal_kb)
    mib=$((kb / 1024))
    if [ "${kb}" -lt "${OPSANY_MIN_MEM_KB}" ]; then
        shell_error_log "Insufficient memory, OpsAny cannot be installed: MemTotal ${mib} MiB (${kb} kB), minimum required is 7 GiB (host-reported)."
        shell_error_log "OpsAny CE ops deployment needs at least 7 GiB, 8 GiB or more is recommended. Please resize the host memory and rerun the installation."
        exit 1
    fi
    if [ "${kb}" -lt "${OPSANY_RECOMMEND_MEM_KB}" ]; then
        shell_warning_log "MemTotal ${mib} MiB is below the recommended 8 GiB; applying the tightest profile p8g (esb/login 3 workers, uWSGI cap 6). Resizing memory is recommended."
    fi
}

# Action-level gate for saas-ce-install.sh. Called before any deploy function.
#   dev implies ops was already installed; all installs ops+dev in one pass.
check_memory_action(){
    local action="$1" kb mib min_kb label need dev_action=0
    case "${action}" in
        base|ops)     min_kb="${OPSANY_OPS_MIN_MEM_KB}"; label="ops/base"; need="7 GiB" ;;
        dev|devops|all) min_kb="${OPSANY_DEV_MIN_MEM_KB}"; label="all/dev";  need="11 GiB"; dev_action=1 ;;
        *) return 0 ;;
    esac
    kb=$(opsany_memtotal_kb)
    mib=$((kb / 1024))
    if [ "${kb}" -lt "${min_kb}" ]; then
        shell_error_log "Insufficient memory for ./saas-ce-install.sh ${action}: MemTotal ${mib} MiB (${kb} kB), ${label} requires at least ${need} (host-reported)."
        shell_error_log "Cloud hosts report ~7.4 GiB for 8G, ~11.1 GiB for 12G and ~15.1 GiB for 16G advertised memory."
        shell_error_log "An 8G host is suitable for ops only; all/dev requires a 12G or larger host. Please resize and rerun."
        if [ "${action}" = "dev" ] || [ "${action}" = "devops" ]; then
            shell_error_log "dev/devops adds the dev group to an existing ops deployment (ops + dev = all); this host cannot hold the ops baseline plus the dev group."
        fi
        exit 1
    fi
    # 11-14 GiB reported (12G advertised) is supported but has limited headroom.
    # Jenkins/Nexus are not installed by the dev branch; warn instead of blocking.
    if [ "${dev_action}" -eq 1 ] && [ "${kb}" -lt 14680064 ]; then
        shell_warning_log "MemTotal ${mib} MiB is in the 11-14 GiB band: all/dev is supported, but headroom is limited. Jenkins/Nexus are not installed by default; if you install them manually, budget ~1.5 GiB more and watch MemAvailable under load."
    fi
}

# opsany_worker_uwsgi_apply <ini> <profile> <u_max>
# processes always follows the tier cap. On p8g cheaper / cheaper-initial drop to
# 2 so each CE SaaS keeps 2 idle workers instead of 3 (or 4 for the dev group).
opsany_worker_uwsgi_apply(){
    local f="$1" profile="$2" u_max="$3"
    [ -f "${f}" ] || return 0
    sed -i -E "s/^processes = [0-9]+/processes = ${u_max}/" "${f}"
    if [ "${profile}" = "p8g" ]; then
        sed -i -E \
            -e "s/^cheaper = [0-9]+/cheaper = 2/" \
            -e "s/^cheaper-initial = [0-9]+/cheaper-initial = 2/" "${f}"
    fi
}

# opsany_worker_celery_apply <conf_root> <app> <profile>
# p8g only: keep the peak concurrency, lower the idle floor to 1.
opsany_worker_celery_apply(){
    local root="$1" app="$2" profile="$3" f args
    [ "${profile}" = "p8g" ] || return 0
    args=$(opsany_worker_celery_args_p8g "${app}") || return 0
    f="${root}/opsany-saas/${app}/${app}-supervisor.ini"
    [ -f "${f}" ] || return 0
    sed -i -E \
        -e "s/--autoscale=[0-9]+,[0-9]+/${args}/" \
        -e "s/--concurrency=[0-9]+/${args}/" "${f}"
}

# opsany_worker_proxy_apply <conf_root> <profile> [quiet]
# p8g only: proxy gunicorn workers 3 -> 2. Proxy celery already runs at 8,1.
opsany_worker_proxy_apply(){
    local root="$1" profile="$2" quiet="${3:-}" f
    [ "${profile}" = "p8g" ] || return 0
    f="${root}/proxy/proxy.ini"
    [ -f "${f}" ] || return 0
    sed -i -E "s/^(command[[:space:]]*=[[:space:]]*gunicorn[[:space:]].*)-w [0-9]+/\1-w 2/" "${f}"
    if [ "${quiet}" != "quiet" ]; then
        shell_log "Proxy gunicorn workers set to 2 (profile p8g)"
    fi
}

# opsany_worker_profile_apply <conf_root> [quiet]
# quiet: still render everything, but suppress the summary logs (used by
# opsany-ce-update.sh for follow-up passes so each upgrade prints the profile once).
opsany_worker_profile_apply(){
    local root="$1" quiet="${2:-}" kb profile params stamp lowmem
    local W_PAA W_ESB W_LOGIN W_APP W_WS U_MAX app f

    # conf has not been laid down yet (or this is a component-only run): nothing to do.
    [ -d "${root}/opsany-paas" ] || return 0

    kb=$(opsany_memtotal_kb)
    profile=$(opsany_worker_profile_resolve) || return 1
    params=$(opsany_worker_profile_params "${profile}") || return 1
    read -r W_PAA W_ESB W_LOGIN W_APP W_WS U_MAX <<< "${params}"
    lowmem=0
    [ "${kb}" -lt "${OPSANY_RECOMMEND_MEM_KB}" ] && lowmem=1

    # Back up BEFORE overwriting anything.
    stamp=$(date +%Y%m%d-%H%M%S)
    mkdir -p "${root}/.worker_profile_bak/${stamp}"
    cp -a "${root}/opsany-paas" "${root}/.worker_profile_bak/${stamp}/" 2>/dev/null || true
    [ -d "${root}/opsany-saas" ] && cp -a "${root}/opsany-saas" "${root}/.worker_profile_bak/${stamp}/" 2>/dev/null
    [ -f "${root}/mysqld.cnf" ] && cp -a "${root}/mysqld.cnf" "${root}/.worker_profile_bak/${stamp}/" 2>/dev/null || true
    [ -d "${root}/mysql" ] && cp -a "${root}/mysql" "${root}/.worker_profile_bak/${stamp}/" 2>/dev/null || true
    [ -f "${root}/proxy/proxy.ini" ] && cp -a "${root}/proxy/proxy.ini" "${root}/.worker_profile_bak/${stamp}/" 2>/dev/null || true

    # PaaS gunicorn/uvicorn worker counts. One -w/--workers per ini, so a plain
    # whole-line regex substitution is both sufficient and idempotent.
    [ -f "${root}/opsany-paas/paas/paas.ini" ] && \
        sed -i -E "s/-w [0-9]+/-w ${W_PAA}/" "${root}/opsany-paas/paas/paas.ini"
    [ -f "${root}/opsany-paas/esb/esb.ini" ] && \
        sed -i -E "s/-w [0-9]+/-w ${W_ESB}/" "${root}/opsany-paas/esb/esb.ini"
    [ -f "${root}/opsany-paas/login/login.ini" ] && \
        sed -i -E "s/-w [0-9]+/-w ${W_LOGIN}/" "${root}/opsany-paas/login/login.ini"
    [ -f "${root}/opsany-paas/appengine/appengine.ini" ] && \
        sed -i -E "s/-w [0-9]+/-w ${W_APP}/" "${root}/opsany-paas/appengine/appengine.ini"
    [ -f "${root}/opsany-paas/websocket/websocket.ini" ] && \
        sed -i -E "s/--workers [0-9]+/--workers ${W_WS}/" "${root}/opsany-paas/websocket/websocket.ini"

    # CE SaaS uWSGI caps (plus p8g idle-worker trims) and p8g celery floors.
    for app in ${OPSANY_CE_UWSGI_APPS}; do
        f="${root}/opsany-saas/${app}/${app}-uwsgi.ini"
        opsany_worker_uwsgi_apply "${f}" "${profile}" "${U_MAX}"
        opsany_worker_celery_apply "${root}" "${app}" "${profile}"
    done
    opsany_worker_proxy_apply "${root}" "${profile}" "${quiet}"

    printf 'profile=%s memtotal_kb=%s lowmem=%s applied=%s\n' \
        "${profile}" "${kb}" "${lowmem}" "${stamp}" > "${root}/.worker_profile"
    # MySQL config is rendered explicitly by the install path (paas-install.sh)
    # and by the mysql upgrade branch only; SaaS/app/paas updates do not restart
    # opsany-base-mysql, so rewriting its cnf (and printing its profile) there is
    # unnecessary noise. See opsany_mysql_profile_apply.
    if [ "${quiet}" != "quiet" ]; then
        shell_log "Worker profile ${profile}: paas=${W_PAA} esb=${W_ESB} login=${W_LOGIN} appengine=${W_APP} websocket=${W_WS} processes=${U_MAX} (CE 12 apps)"
        if [ "${profile}" = "p8g" ]; then
            shell_log "Worker profile p8g idle trims: uWSGI cheaper/cheaper-initial=2, celery idle floor=1 (control/job/cmdb/cmp/monitor/rbac/workbench), proxy gunicorn=2"
        fi
    fi
}

# opsany_worker_profile_apply_app <conf_root> <app>
# A SaaS component install/update copies conf/opsany-saas/<app>/* over the
# mounted tree, which bounces that app's uWSGI `processes` (and on p8g its
# cheaper/initial and celery idle floor) back to the repo defaults. Re-render
# that single app's uWSGI + supervisor ini and stop.
# The memory tier and MySQL config were already rendered by paas-install.sh:205
# BEFORE opsany-base-mysql is created at :246; no PaaS ini, marker, backup dir,
# MySQL file or container restart belongs to this component-only path.
opsany_worker_profile_apply_app(){
    local root="$1" app="${2:-}" profile params f
    local W_PAA W_ESB W_LOGIN W_APP W_WS U_MAX
    case " ${OPSANY_CE_UWSGI_APPS} " in
        *" ${app} "*) ;;
        *) shell_error_log "Invalid component app for profile apply: ${app}"; return 1 ;;
    esac
    [ -d "${root}/opsany-paas" ] || return 0
    profile=$(opsany_worker_profile_resolve) || return 1
    params=$(opsany_worker_profile_params "${profile}") || return 1
    read -r W_PAA W_ESB W_LOGIN W_APP W_WS U_MAX <<< "${params}"
    f="${root}/opsany-saas/${app}/${app}-uwsgi.ini"
    opsany_worker_uwsgi_apply "${f}" "${profile}" "${U_MAX}"
    opsany_worker_celery_apply "${root}" "${app}" "${profile}"
    shell_log "Component ${app}: re-applied uWSGI processes=${U_MAX} (profile ${profile}, MySQL config untouched)"
}

# opsany_worker_profile_apply_app_p8g <conf_root> <app>
# Upgrade branches copy SaaS templates back on every tier. Only p8g needs the
# extra idle-worker trims to survive that copy; every other tier keeps its
# pre-existing upgrade path untouched (16G is explicitly out of scope).
opsany_worker_profile_apply_app_p8g(){
    local root="$1" app="${2:-}" profile
    profile=$(opsany_worker_profile_resolve) || return 1
    [ "${profile}" = "p8g" ] || return 0
    opsany_worker_profile_apply_app "${root}" "${app}"
}

# opsany_worker_profile_apply_proxy <conf_root>
# Proxy update branches copy conf/proxy/proxy.ini back before docker run, which
# would bounce the p8g gunicorn worker trim back to 3. Re-render just that file;
# no MySQL, PaaS/SaaS ini, backup dir or container restart belongs to this path.
opsany_worker_profile_apply_proxy(){
    local root="$1" profile
    [ -f "${root}/proxy/proxy.ini" ] || return 0
    profile=$(opsany_worker_profile_resolve) || return 1
    opsany_worker_proxy_apply "${root}" "${profile}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    case "${1:-}" in
        --profile) opsany_worker_profile ;;
        --check)   check_memory ;;
        --check-action) check_memory_action "${2:?usage: --check-action <ops|dev|all|...>}" ;;
        --apply)   opsany_worker_profile_apply "${2:?usage: --apply <conf_root>}" ;;
        *) echo "Usage: $0 {--profile|--check|--check-action <action>|--apply <conf_root>}"; exit 2 ;;
    esac
fi
