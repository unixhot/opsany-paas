#!/usr/bin/env bash
# ============================================================================
# OpsAny OS Lab 管理脚本（19 台 systemd 主机）
#   ./lab.sh up [服务名...]      拉起全部或指定发行版
#   ./lab.sh down / clean        停止移除 / 连卷一起清
#   ./lab.sh pull                预拉镜像（第一次建议先跑）
#   ./lab.sh status              容器状态
#   ./lab.sh verify              校验发行版 / machine-id 唯一性 / 4 个端口
#   ./lab.sh systemd             逐台验证 systemd 能启动服务（探针 active + enabled）
#   ./lab.sh service-test [名称] 逐台 systemctl restart 探针，验证 start/restart 真可用
#   ./lab.sh ports               输出 22/8888/9100/10050 完整端口对照表
#   ./lab.sh hosts               输出可直接贴进 OpsAny 的纳管清单
#   ./lab.sh ssh <服务名>        SSH 进某台
#   ./lab.sh exec <服务名> <cmd> 在容器内执行命令
#   ./lab.sh fix-ssh <服务名>    手动重启 sshd
#   ./lab.sh reset <服务名>      清除初始化哨兵并重启（会重置 machine-id）
#
# 环境变量：
#   LAB_ROOT_PASS   统一 root 密码，默认 Opsany@2026
#   LAB_SUBNET      自定义网段，默认 172.28.50.0/24
#   LAB_SSH_HOST    ssh/hosts 用的宿主机地址，默认 127.0.0.1
#   LAB_DIRECT_IP=1 直接用容器 IP + 原生端口纳管（Linux 宿主机推荐）
#   LAB_PORT_PROBE=0 关闭 8888/9100/10050 占位服务（装真实 Agent 时用）
# ============================================================================
set -u

cd "$(dirname "$0")" || exit 1

# ---- compose 命令兼容（仅在实际需要 Docker 的子命令里检查）----
DC=""
ensure_docker() {
  [ -n "$DC" ] && return 0
  if docker compose version >/dev/null 2>&1; then
    DC="docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then
    DC="docker-compose"
  else
    echo "未找到 docker compose / docker-compose，请在 Linux 测试机上运行" >&2
    exit 1
  fi
}

# ---- 服务清单：名称 SSH OpsMini NodeExporter Zabbix 容器IP ----
read -r -d '' HOSTS <<'EOF' || true
centos7        2211  8811  9111  10011  172.28.50.11
centos-stream9 2212  8812  9112  10012  172.28.50.12
rocky8         2213  8813  9113  10013  172.28.50.13
rocky9         2214  8814  9114  10014  172.28.50.14
alma9          2215  8815  9115  10015  172.28.50.15
oracle9        2216  8816  9131  10016  172.28.50.16
amzn2023       2217  8817  9117  10017  172.28.50.17
fedora41       2218  8818  9118  10018  172.28.50.18
ubuntu2004     2219  8819  9119  10019  172.28.50.19
ubuntu2204     2220  8820  9120  10020  172.28.50.20
ubuntu2404     2221  8821  9121  10021  172.28.50.21
debian12       2222  8822  9122  10022  172.28.50.22
opensuse15     2223  8823  9123  10023  172.28.50.23
openeuler22    2224  8824  9124  10024  172.28.50.24
anolis8        2225  8825  9125  10025  172.28.50.25
alma8          2226  8826  9126  10026  172.28.50.26
anolis23       2227  8827  9127  10027  172.28.50.27
openeuler24    2228  8828  9128  10028  172.28.50.28
debian11       2230  8830  9130  10030  172.28.50.30
EOF

all_services() { echo "$HOSTS" | awk 'NF {print $1}'; }
field_of()     { echo "$HOSTS" | awk -v n="$1" -v c="$2" '$1==n {print $c}'; }
ip_of()        { field_of "$1" 6; }

PASS="${LAB_ROOT_PASS:-Opsany@2026}"
SSH_HOST="${LAB_SSH_HOST:-127.0.0.1}"

# cgroup v1 老宿主机自动加载 override（v2 主机不挂载 cgroup，使用 Docker 私有层级）
COMPOSE_ARGS="-f docker-compose.yml"
if [ -d /sys/fs/cgroup ] && [ "$(stat -fc %T /sys/fs/cgroup 2>/dev/null || true)" = "tmpfs" ]; then
  COMPOSE_ARGS="$COMPOSE_ARGS -f docker-compose.cgroupv1.yml"
  echo "(检测到 cgroup v1 宿主机，已自动加载 override)"
fi

# hosts / ports / ssh / 用法说明不需要本机有 Docker
case "${1:-}" in
  ""|hosts|ports|ssh) ;;
  *) ensure_docker ;;
esac

running() { docker ps --format '{{.Names}}' | grep -qx "lab-$1"; }
port_ok()  { nc -z -w 1 "$1" "$2" >/dev/null 2>&1; }

case "${1:-}" in
  up)
    shift
    echo "==> 启动 OS Lab ..."
    $DC $COMPOSE_ARGS up -d "$@"
    echo "==> 首次启动需要装包，约 1~3 分钟。用 ./lab.sh verify 检查就绪状态。"
    ;;

  pull)
    echo "==> 预拉镜像（建议先跑，国内源慢的可先配 mirror）..."
    $DC $COMPOSE_ARGS pull
    ;;

  down)
    $DC $COMPOSE_ARGS down
    ;;

  clean)
    echo "==> 移除容器、网络、卷（镜像保留）"
    $DC $COMPOSE_ARGS down --volumes --remove-orphans
    ;;

  status|ps)
    $DC $COMPOSE_ARGS ps
    ;;

  logs)
    shift
    $DC $COMPOSE_ARGS logs -f --tail=200 "${1:?用法: lab.sh logs <服务名>}"
    ;;

  ssh)
    svc="${2:?用法: lab.sh ssh <服务名>}"
    sshp=$(field_of "$svc" 2); ip=$(ip_of "$svc")
    [ -n "$sshp" ] || { echo "未知服务: $svc" >&2; exit 1; }
    if [ "${LAB_DIRECT_IP:-0}" = "1" ]; then
      target="$ip"; tport=22
    else
      target="$SSH_HOST"; tport="$sshp"
    fi
    echo "==> ssh root@$target -p $tport  (密码 $PASS)"
    exec ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -p "$tport" "root@$target"
    ;;

  exec)
    svc="${2:?用法: lab.sh exec <服务名> <命令>}"
    shift 2
    exec docker exec -it "lab-$svc" "${@:-sh}"
    ;;

  fix-ssh)
    svc="${2:?用法: lab.sh fix-ssh <服务名>}"
    echo "==> 重启 lab-$svc 的 sshd"
    docker exec "lab-$svc" sh -c \
      'systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || /usr/sbin/sshd' \
      || docker exec "lab-$svc" /usr/sbin/sshd
    ;;

  reset)
    svc="${2:?用法: lab.sh reset <服务名>}"
    echo "==> 清除 lab-$svc 初始化哨兵并重启（machine-id 会变化，OpsAny 会视为新主机）"
    docker exec "lab-$svc" rm -f /etc/opsany-lab.initialized
    docker restart "lab-$svc"
    ;;

  hosts)
    printf '%-18s %-16s %-8s %-16s %-8s %s\n' "服务名" "纳管IP" "SSH端口" "容器IP" "账号" "密码"
    printf '%-18s %-16s %-8s %-16s %-8s %s\n' "------------------" "----------------" "--------" "----------------" "--------" "----------"
    if [ "${LAB_DIRECT_IP:-0}" = "1" ]; then
      echo "$HOSTS" | awk -v p="$PASS" 'NF {printf "%-18s %-16s %-8s %-16s %-8s %s\n", $1, $6, "22", $6, "root", p}'
      echo
      echo "# 模式：直连容器 IP（Linux 宿主机推荐）每台一个独立 IP，OpsAny 以 IP 为主键也不会资产合并"
      echo "# 四端口均为原生端口：22 / 8888 / 9100 / 10050，完整对照见 ./lab.sh ports"
    else
      echo "$HOSTS" | awk -v h="$SSH_HOST" -v p="$PASS" 'NF {printf "%-18s %-16s %-8s %-16s %-8s %s\n", $1, h, $2, $6, "root", p}'
      echo
      echo "# 模式：宿主机端口映射。若 OpsAny 以 IP 为主键，同 IP 不同端口可能判重 -> LAB_DIRECT_IP=1"
      echo "# 其余端口见 ./lab.sh ports"
    fi
    ;;

  ports)
    printf '%-18s %-16s %-12s %-14s %-14s %-15s %s\n' \
      "服务名" "容器IP" "22 sshd" "8888 OpsMini" "9100 NodeExp" "10050 Zabbix" "宿主机映射"
    printf '%-18s %-16s %-12s %-14s %-14s %-15s %s\n' \
      "------------------" "----------------" "------------" "--------------" "--------------" "---------------" "----------"
    echo "$HOSTS" | awk -v h="$SSH_HOST" 'NF {
      printf "%-18s %-16s %-12s %-14s %-14s %-15s %s:{%s,%s,%s,%s}\n",
        $1, $6, $2":22", $3":8888", $4":9100", $5":10050", h, $2, $3, $4, $5
    }'
    echo
    echo "# 格式：宿主机端口:容器端口；LAB_DIRECT_IP=1 时直接用 容器IP:{22,8888,9100,10050}"
    echo "# 8888/9100/10050 由 opsany-lab-ports.service 占位监听；装真实 Agent 前先执行："
    echo "#   systemctl disable --now opsany-lab-ports"
    ;;

  verify)
    echo "==> 校验 OS Lab（端口列 = 容器 IP 直连探测，反映服务是否真在监听）"
    printf '%-18s %-8s %-34s %-18s %-10s %s\n' "服务名" "端口" "发行版" "hostname" "machine-id" "PID1"
    tmp=$(mktemp)
    echo "$HOSTS" | while read -r svc sshp opsp nodep zbxp ip; do
      [ -n "$svc" ] || continue
      container="lab-$svc"
      if ! running "$svc"; then
        printf '%-18s %-8s %s\n' "$svc" "NO" "容器未运行"
        continue
      fi
      # 始终直连容器 IP + 原生端口：宿主机映射端口由 docker-proxy 监听，
      # 即使容器内服务没起来 nc -z 照样成功（假阳性）。直连才能验出真实监听。
      h="$ip"; a=22; b=8888; c=9100; d=10050
      n=0
      port_ok "$h" "$a" && n=$((n+1))
      port_ok "$h" "$b" && n=$((n+1))
      port_ok "$h" "$c" && n=$((n+1))
      port_ok "$h" "$d" && n=$((n+1))
      pretty=$(docker exec "$container" sh -c '. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}"' 2>/dev/null)
      # 部分镜像（如 openEuler）没有 hostname 命令，直接读 /etc/hostname
      hname=$(docker exec "$container" cat /etc/hostname 2>/dev/null | tr -d '\r')
      mid=$(docker exec "$container" cat /etc/machine-id 2>/dev/null | cut -c1-8)
      pid1=$(docker exec "$container" sh -c 'read -r c < /proc/1/comm; echo "$c"' 2>/dev/null)
      [ -n "$pretty" ] || pretty="(初始化中)"
      [ -n "$mid" ] && echo "$mid" >> "$tmp"
      printf '%-18s %-8s %-34.34s %-18.18s %-10s %s\n' \
        "$svc" "${n}/4" "$pretty" "$hname" "${mid:--}" "${pid1:--}"
    done
    dup=$(sort "$tmp" | uniq -d)
    rm -f "$tmp"
    echo
    if [ -n "$dup" ]; then
      echo "!! machine-id 重复: $dup  -> OpsAny 会把这些主机合并成一条资产"
    else
      echo "OK  machine-id 全部唯一"
    fi
    echo "提示：容器共享宿主机内核，uname -r / /proc/cpuinfo / DMI product_uuid 在所有节点上相同。"
    ;;

  systemd)
    echo "==> 验证 systemd 可启动服务（PID1 / 系统状态 / 探针服务）"
    printf '%-18s %-10s %-18s %-10s %-12s %s\n' "服务名" "PID1" "is-system-running" "probe" "enabled" "结论"
    bad=$(mktemp)
    ran=$(mktemp)
    echo "$HOSTS" | while read -r svc rest; do
      [ -n "$svc" ] || continue
      container="lab-$svc"
      if ! running "$svc"; then
        printf '%-18s %s\n' "$svc" "未启动（跳过）"
        continue
      fi
      echo "$svc" >> "$ran"
      pid1=$(docker exec "$container" sh -c 'read -r c < /proc/1/comm; echo "$c"' 2>/dev/null)
      state=$(docker exec "$container" systemctl is-system-running 2>/dev/null | head -1 | tr -d '[:space:]')
      probe=$(docker exec "$container" systemctl is-active opsany-probe 2>/dev/null | head -1 | tr -d '[:space:]')
      enabled=$(docker exec "$container" systemctl is-enabled opsany-probe 2>/dev/null | head -1 | tr -d '[:space:]')
      marker=$(docker exec "$container" cat /run/opsany-lab/systemd-ok 2>/dev/null | tr -d '[:space:]')
      ok=yes
      [ "$pid1" = "systemd" ] || ok=no
      case "$state" in running|degraded) ;; *) ok=no ;; esac
      [ "$probe" = "active" ] || ok=no
      case "$enabled" in enabled*) ;; *) ok=no ;; esac
      [ "$marker" = "OK" ] || ok=no
      [ "$ok" = "yes" ] || echo "$svc" >> "$bad"
      printf '%-18s %-10s %-18s %-10s %-12s %s\n' \
        "$svc" "${pid1:--}" "${state:--}" "${probe:--}" "${enabled:--}" "$([ "$ok" = yes ] && echo PASS || echo FAIL)"
    done
    n=$(wc -l < "$bad" | tr -d ' ')
    total=$(wc -l < "$ran" | tr -d ' ')
    allcnt=$(all_services | wc -l | tr -d ' ')
    skipped=$((allcnt - total))
    rm -f "$bad" "$ran"
    echo
    if [ "$total" = "0" ]; then
      echo "!! 没有任何容器在运行，先执行 ./lab.sh up"
    elif [ "$n" = "0" ]; then
      echo "OK  已启动的 $total 台全部通过：systemd 为 PID 1，探针服务已 enabled 且 active"
    else
      echo "!! 已启动的 $total 台中 $n 台未通过，检查 journalctl -u opsany-probe 与容器日志"
    fi
    [ "$skipped" -gt 0 ] && echo "    （另有 $skipped 台未启动，已跳过，不计入失败）"
    echo "注：容器里 is-system-running 常见为 degraded（无 udev/getty），属正常，脚本按 running|degraded 判定。"
    ;;

  service-test)
    shift
    target="$*"
    [ -n "$target" ] || target=$(all_services)
    echo "==> 逐台 systemctl restart opsany-probe，验证服务启动/重启链路"
    printf '%-18s %-8s %-8s %-8s %s\n' "服务名" "counter" "active" "marker" "结论"
    for svc in $target; do
      container="lab-$svc"
      if ! running "$svc"; then
        printf '%-18s %s\n' "$svc" "容器未运行"
        continue
      fi
      before=$(docker exec "$container" cat /run/opsany-lab/counter 2>/dev/null | tr -d '[:space:]')
      docker exec "$container" systemctl restart opsany-probe >/dev/null 2>&1
      after=$(docker exec "$container" cat /run/opsany-lab/counter 2>/dev/null | tr -d '[:space:]')
      active=$(docker exec "$container" systemctl is-active opsany-probe 2>/dev/null | head -1 | tr -d '[:space:]')
      marker=$(docker exec "$container" cat /run/opsany-lab/systemd-ok 2>/dev/null | tr -d '[:space:]')
      ok=no
      if [ "$active" = "active" ] && [ "$marker" = "OK" ] \
         && [ -n "$before" ] && [ -n "$after" ] && [ "$after" -gt "$before" ] 2>/dev/null; then
        ok=yes
      fi
      printf '%-18s %-8s %-8s %-8s %s\n' "$svc" "${before:--}→${after:--}" "$active" "$marker" "$([ "$ok" = yes ] && echo PASS || echo FAIL)"
    done
    echo
    echo "装真实 Agent 时可照此验证：systemctl daemon-reload && systemctl enable --now <你的服务>"
    ;;

  *)
    sed -n '2,28p' "$0"
    ;;
esac
