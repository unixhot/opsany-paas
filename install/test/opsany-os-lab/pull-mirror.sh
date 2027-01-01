#!/usr/bin/env bash
# ============================================================================
# 国内镜像源预拉脚本 —— 解决 Docker Hub 不通的问题
#
# 原理：通过 docker.m.daocloud.io 拉取镜像，再 docker tag 回 compose 里的原始
#       镜像名。compose / lab.sh / daemon 全部不用改，也不需要重启 docker
#       （这台机器上还跑着 OpsAny 平台容器，重启 daemon 会中断服务）。
#
# 前缀规则（重要）：
#   centos:7                        -> docker.m.daocloud.io/library/centos:7
#   ubuntu:22.04                    -> docker.m.daocloud.io/library/ubuntu:22.04
#   openeuler/openeuler:22.03-lts-sp4 -> docker.m.daocloud.io/openeuler/openeuler:...
#   openanolis/anolisos:8|:23         -> registry.openanolis.cn/openanolis/anolisos:...（官方仓库）
#   quay.io/... / container-registry.oracle.com/... -> 直连（非 Docker Hub）
#
# 用法：
#   ./pull-mirror.sh                                  # 拉取 compose 里全部镜像
#   ./pull-mirror.sh centos:7 rockylinux:9 ubuntu:22.04   # 只拉指定镜像
#   LAB_MIRROR=hub.rat.dev ./pull-mirror.sh          # 换备用源
# ============================================================================
set -u

cd "$(dirname "$0")" || exit 1
MIRROR="${LAB_MIRROR:-docker.m.daocloud.io}"

if [ "$#" -gt 0 ]; then
  IMAGES="$*"
else
  IMAGES=$(grep -E '^[[:space:]]+image:' docker-compose.yml \
           | sed -E 's/^[[:space:]]+image:[[:space:]]+//' \
           | sed -E 's/[[:space:]]+#.*$//' \
           | sort -u)
fi

echo "==> 镜像源: $MIRROR"
echo "==> 待拉镜像: $(echo "$IMAGES" | wc -w | tr -d ' ') 个"
echo

ok=0
fail=0
for img in $IMAGES; do
  case "$img" in
    quay.io/*|container-registry.oracle.com/*|*.aliyuncs.com/*|registry.*)
      src="$img" ;;                       # 非 Docker Hub，直连
    openanolis/*)
      # daocloud 没有 openanolis 命名空间，走龙蜥官方 registry（实测直连可达）
      src="registry.openanolis.cn/$img" ;;
    */*)
      src="$MIRROR/$img" ;;               # Docker Hub 带命名空间
    *)
      src="$MIRROR/library/$img" ;;       # Docker Hub 官方镜像（library）
  esac

  printf '  %-50s <= %s\n' "$img" "$src"
  if timeout 300 docker pull "$src" > /tmp/pull-mirror.log 2>&1; then
    if [ "$src" != "$img" ]; then
      docker tag "$src" "$img" >/dev/null 2>&1 || { echo "      FAIL: tag 失败"; fail=$((fail+1)); continue; }
    fi
    echo "      OK"
    ok=$((ok+1))
  else
    echo "      FAIL: $(tail -1 /tmp/pull-mirror.log | cut -c1-140)"
    fail=$((fail+1))
  fi
done

echo
echo "==> 完成：成功 $ok，失败 $fail"
echo "==> 之后直接 ./lab.sh up 即可（本地已有同名镜像，compose 不会再访问 Docker Hub）"
[ "$fail" -eq 0 ]
