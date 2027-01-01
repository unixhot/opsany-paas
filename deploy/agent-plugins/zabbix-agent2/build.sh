#!/bin/bash
#==========================================================
# 构建「静态 Zabbix Agent 2」发布包（一个 arch 一个 tar.gz，跨发行版通用）
#
# 为什么不是简单 go build：
#   agent2 的 Go 代码通过 cgo 链接 Zabbix 的 C 静态库（libzbxcommon.a /
#   libzbxcomms.a / libzbxcrypto.a ...），必须先 ./configure --enable-agent2
#   编译 C 部分，再编 Go 部分。所以构建必须在 Linux 上做。
#
# 为什么用 alpine + musl：
#   musl 静态链接出来的二进制不依赖目标机的 glibc/OpenSSL 版本，
#   CentOS 7（glibc 2.17）到 openEuler 24 都能直接跑，真正做到「一包通吃」。
#   官方 CDN 只提供经典 agent（zabbix_agentd）的 amd64/i386 静态归档，
#   没有 agent2、没有 arm64 —— 所以 agent2 必须自己编。
#
# 为什么 arm64 是交叉编译：
#   构建机通常是 x86_64，没有 qemu binfmt 就跑不了 arm64 容器。
#   这里用 musl.cc 的 aarch64 交叉工具链，在 x86 上直接出一个 arm64 静态二进制，
#   速度接近原生（不需要模拟）。
#
# 用法（在任意装了 docker 的 Linux 主机上）：
#   ./build.sh                       # 8.0.0 的 amd64 + arm64
#   ARCHES=arm64 ./build.sh          # 只建 arm64
#   ZBX_VERSION=7.0.3 ./build.sh     # 指定版本（要和 zabbix server 大版本对齐）
#   PCRE2_URL="https://ghproxy.net/https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.45/pcre2-10.45.tar.gz" ./build.sh
#                                    # GitHub 拉不动时指定 pcre2 镜像
#
# 产物：
#   dist/zabbix-agent2-<ver>-linux-<arch>.tar.gz
#     包含 sbin/zabbix_agent2、etc/zabbix_agent2.conf、systemd/zabbix-agent2.service、
#     MANIFEST（版本/arch/sha256/构建时间）
#==========================================================
set -euo pipefail

ZBX_VERSION="${ZBX_VERSION:-8.0.0}"
PCRE2_VERSION="${PCRE2_VERSION:-10.45}"
# zlib：Zabbix 的 Go 链接（CGO_LDFLAGS）里有 -lz，交叉编译时宿主机的 libz.a 是
# amd64 的、链接器找不到目标架构的 libz → "cannot find -lz"（arm64 实测踩到）。
# 所以要自己编一份目标架构的静态 libz.a 到同一个 PREFIX。
ZLIB_VERSION="${ZLIB_VERSION:-1.3.1}"
ARCHES="${ARCHES:-amd64 arm64}"
OUT_DIR="${OUT_DIR:-$(cd "$(dirname "$0")" && pwd)/dist}"
CACHE_DIR="${CACHE_DIR:-$(cd "$(dirname "$0")" && pwd)/cache}"

ZBX_URL="https://cdn.zabbix.com/zabbix/sources/stable/${ZBX_VERSION%.*}/zabbix-${ZBX_VERSION}.tar.gz"
# GitHub releases 国内经常拉不动（demo 实测：45MB 的 zabbix 源码 1 分钟下完，
# 2MB 的 pcre2 卡住不动）。需要时用 PCRE2_URL 指到镜像：
#   PCRE2_URL="https://ghproxy.net/https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.45/pcre2-10.45.tar.gz" ./build.sh
PCRE2_URL="${PCRE2_URL:-https://github.com/PCRE2Project/pcre2/releases/download/pcre2-${PCRE2_VERSION}/pcre2-${PCRE2_VERSION}.tar.gz}"
ZLIB_URL="${ZLIB_URL:-https://zlib.net/fossils/zlib-${ZLIB_VERSION}.tar.gz}"

# 国内跑构建时 apk / docker hub 都不通，用阿里云 apk 源 + daocloud 镜像站。
# 本机能直连 docker hub 时改 IMAGE=alpine:3.22 即可。
IMAGE="${IMAGE:-docker.m.daocloud.io/library/alpine:3.22}"
APK_MIRROR="${APK_MIRROR:-mirrors.aliyun.com}"
GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"

HOST_ARCH="$(uname -m)"
# 构建容器必须跑在宿主平台：交叉编译时容器仍是 x86，只是 CC/GOARCH 指向目标架构。
# 不显式指定会被本地残留的异架构 manifest 带偏（exec format error）。
case "${HOST_ARCH}" in
    x86_64|amd64)  HOST_PLATFORM="linux/amd64" ;;
    aarch64|arm64) HOST_PLATFORM="linux/arm64" ;;
    *)             HOST_PLATFORM="" ;;
esac
PLATFORM_ARG=""
[ -n "${HOST_PLATFORM}" ] && PLATFORM_ARG="--platform=${HOST_PLATFORM}"

log() { echo "[$(date '+%H:%M:%S')] $*"; }

# fetch <url> <cache-file>
fetch() {
    local url="$1" out="$2"
    if [ -s "${out}" ]; then
        log "  缓存命中 $(basename "${out}")"
        return 0
    fi
    log "  下载 ${url}"
    curl -fsSL --retry 3 -o "${out}.part" "${url}"
    mv "${out}.part" "${out}"
}

mkdir -p "${OUT_DIR}" "${CACHE_DIR}/toolchains"

fetch "${ZBX_URL}" "${CACHE_DIR}/zabbix-${ZBX_VERSION}.tar.gz"
fetch "${PCRE2_URL}" "${CACHE_DIR}/pcre2-${PCRE2_VERSION}.tar.gz"
fetch "${ZLIB_URL}" "${CACHE_DIR}/zlib-${ZLIB_VERSION}.tar.gz"

for ARCH in ${ARCHES}; do
    case "${ARCH}" in
        amd64) TRIPLE="x86_64-linux-musl";   NATIVE="x86_64";  GOARCH_="amd64" ;;
        arm64) TRIPLE="aarch64-linux-musl";  NATIVE="aarch64"; GOARCH_="arm64" ;;
        arm)   TRIPLE="arm-linux-musleabihf";NATIVE="armv7l";  GOARCH_="arm"   ;;
        386)   TRIPLE="i486-linux-musl";     NATIVE="i686";    GOARCH_="386"   ;;
        *)     log "跳过不支持的架构 ${ARCH}"; continue ;;
    esac

    if [ "${HOST_ARCH}" = "${NATIVE}" ]; then
        CROSS=0
        log "==== ${ARCH}（原生编译） ===="
    else
        CROSS=1
        log "==== ${ARCH}（交叉编译，${TRIPLE}） ===="
        fetch "https://musl.cc/${TRIPLE}-cross.tgz" "${CACHE_DIR}/toolchains/${TRIPLE}-cross.tgz"
    fi

    docker run --rm ${PLATFORM_ARG} \
        -e ZBX_VERSION="${ZBX_VERSION}" \
        -e PCRE2_VERSION="${PCRE2_VERSION}" \
        -e ZLIB_VERSION="${ZLIB_VERSION}" \
        -e ZBX_URL="${ZBX_URL}" \
        -e ARCH="${ARCH}" \
        -e TRIPLE="${TRIPLE}" \
        -e CROSS="${CROSS}" \
        -e GOARCH_="${GOARCH_}" \
        -e APK_MIRROR="${APK_MIRROR}" \
        -e GOPROXY="${GOPROXY}" \
        -v "${OUT_DIR}:/out" \
        -v "${CACHE_DIR}:/cache" \
        "${IMAGE}" sh -c '
set -eu
sed -i "s#dl-cdn.alpinelinux.org#${APK_MIRROR}#g" /etc/apk/repositories
apk add --no-cache build-base go curl tar linux-headers pkgconf pcre2-dev zlib-static autoconf automake libtool >/dev/null 2>&1
echo "  go: $(go version | awk "{print \$3}")"

# ---------- 交叉工具链 ----------
CONFIGURE_HOST=""
if [ "${CROSS}" = "1" ]; then
    TC="/opt/${TRIPLE}-cross"
    if [ ! -x "${TC}/bin/${TRIPLE}-gcc" ]; then
        tar xzf "/cache/toolchains/${TRIPLE}-cross.tgz" -C /opt
    fi
    export PATH="${TC}/bin:${PATH}"
    export CC="${TRIPLE}-gcc"
    CONFIGURE_HOST="--host=${TRIPLE}"
    echo "  cc: $(${CC} --version | head -1)"
fi

# pcre2 是 agent2 的硬依赖（Zabbix 6.0 起不可关闭），且 Go 静态链接必须要 .a。
# 原生/交叉统一自己编静态库：直接用 apk 的 pcre2-dev 静态链接会报
# "cannot find -lpcre2-8 / have you installed the static version"。
# 另外不显式传 --with-libpcre2 时 configure 默认走 pcre1（"using old pcre
# library by default"），报 cannot find pkg-config package for libpcre。
# 两个都是实际踩过的坑。
PREFIX="/opt/deps-${ARCH}"
if [ ! -f "${PREFIX}/lib/libpcre2-8.a" ]; then
    cd /tmp && tar xzf "/cache/pcre2-${PCRE2_VERSION}.tar.gz"
    cd "pcre2-${PCRE2_VERSION}"
    ./configure ${CONFIGURE_HOST} --prefix="${PREFIX}" \
        --enable-static --disable-shared --disable-pcre2grep-callout \
        >/tmp/pcre2-conf.log 2>&1 || { tail -20 /tmp/pcre2-conf.log; exit 1; }
    make -j"$(nproc)" >/tmp/pcre2-make.log 2>&1 || { tail -30 /tmp/pcre2-make.log; exit 1; }
    make install >>/tmp/pcre2-make.log 2>&1
    echo "  pcre2: ${PREFIX} 已就绪"
fi
# zlib 静态库：交叉时宿主的 libz.a 架构不对，Go 链接阶段会报 cannot find -lz
if [ ! -f "${PREFIX}/lib/libz.a" ]; then
    cd /tmp && tar xzf "/cache/zlib-${ZLIB_VERSION}.tar.gz"
    cd "zlib-${ZLIB_VERSION}"
    CC="${CC:-gcc}" CFLAGS="-O2 -fPIC" ./configure --static --prefix="${PREFIX}" \
        >/tmp/zlib-conf.log 2>&1 || { tail -20 /tmp/zlib-conf.log; exit 1; }
    make -j"$(nproc)" >/tmp/zlib-make.log 2>&1 || { tail -30 /tmp/zlib-make.log; exit 1; }
    make install >>/tmp/zlib-make.log 2>&1
    echo "  zlib: ${PREFIX} 已就绪"
fi

PCRE_OPT="--with-libpcre2=${PREFIX}"
export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig"

# ---------- 编译 zabbix ----------
mkdir -p /build && cd /build
cp "/cache/zabbix-${ZBX_VERSION}.tar.gz" zbx.tar.gz
tar xzf zbx.tar.gz --strip-components=1

# alpine 自带的 go 版本偏老（go.mod 要 1.25.12，alpine 3.22 只有 1.24）。
# 不用 GOTOOLCHAIN=auto 自动下：那条路要走 sumdb，离线/受限网络下会卡在校验。
# 这里直接下官方固定版本的 tar.gz，GOTOOLCHAIN=local 彻底关掉自动切换。
GO_VERSION="${GO_VERSION:-$(awk "/^go /{print \$2; exit}" src/go/go.mod)}"
GOHOSTARCH="$(go env GOHOSTARCH)"
GOROOT_DIR="/opt/go-${GO_VERSION}"
if [ ! -x "${GOROOT_DIR}/bin/go" ]; then
    GTAR="/cache/go${GO_VERSION}.linux-${GOHOSTARCH}.tar.gz"
    if [ ! -s "${GTAR}" ]; then
        curl -fsSL --retry 3 -o "${GTAR}.part" \
            "https://golang.google.cn/dl/go${GO_VERSION}.linux-${GOHOSTARCH}.tar.gz" \
            || { echo "go ${GO_VERSION} 下载失败"; exit 1; }
        mv "${GTAR}.part" "${GTAR}"
    fi
    tar xzf "${GTAR}" -C /opt && mv /opt/go "${GOROOT_DIR}"
fi
export GOROOT="${GOROOT_DIR}"
export PATH="${GOROOT_DIR}/bin:${PATH}"
export GOTOOLCHAIN=local
echo "  go: $(go version)"

./configure \
    --enable-agent2 \
    ${CONFIGURE_HOST} \
    ${PCRE_OPT} \
    --without-openssl \
    --without-gnutls \
    --without-mysql \
    --without-postgresql \
    --without-sqlite3 \
    --without-libxml2 \
    --without-libcurl \
    >/tmp/configure.log 2>&1 || { echo "CONFIGURE 失败"; tail -40 /tmp/configure.log; exit 1; }

# CGO_LDFLAGS 由 configure 生成（含所有 libzbx*.a 与 pcre2），这里补 -static。
# 还要补 -L${PREFIX}/lib：configure 只给 C 二进制的链接行加了 -L，
# 生成的 go Makefile CGO_LDFLAGS 里没有（实测：不补就 cannot find -lpcre2-8）。
# 不能用 make 命令行覆盖 —— 会把 configure 算好的库列表整个冲掉。
sed -i "s|^CGO_LDFLAGS = |CGO_LDFLAGS = -static -L${PREFIX}/lib |" src/go/Makefile

# GOOS/GOARCH 必须走 make 命令行变量，不能放环境变量：
# Makefile 里是 GOOS = `go env GOOS`，环境变量会被这个赋值盖掉，
# 导致 go build 收到字面量 "go env GOOS" 报 unsupported GOOS/GOARCH pair。
# 交叉编译时 CC 同理要显式传，否则 cgo 会用回原生 gcc。
MAKE_VARS="GOOS=linux GOARCH=${GOARCH_}"
if [ "${CROSS}" = "1" ]; then
    MAKE_VARS="${MAKE_VARS} CC=${TRIPLE}-gcc"
fi

CGO_ENABLED=1 GOPROXY="${GOPROXY}" GOSUMDB=off GOFLAGS=-mod=mod \
    make -j"$(nproc)" ${MAKE_VARS} \
    >/tmp/make.log 2>&1 || { echo "MAKE 失败"; tail -50 /tmp/make.log; exit 1; }

BIN=$(find . -type f -name zabbix_agent2 -perm -u+x | grep -v "\.go$" | head -1)
[ -n "${BIN}" ] || { echo "未找到 zabbix_agent2 产物"; exit 1; }
echo "  产物: ${BIN} ($(stat -c %s "${BIN}") bytes)"
echo "  文件类型: $(head -c 20 "${BIN}" | od -An -tx1 | head -1)"
ldd "${BIN}" 2>&1 | sed "s/^/    ldd: /" || true

# ---------- 打包 ----------
PKG="zabbix-agent2-${ZBX_VERSION}-linux-${ARCH}"
rm -rf "/tmp/${PKG}"
mkdir -p "/tmp/${PKG}/sbin" "/tmp/${PKG}/etc" "/tmp/${PKG}/systemd"
install -m 0755 "${BIN}" "/tmp/${PKG}/sbin/zabbix_agent2"

cat > "/tmp/${PKG}/etc/zabbix_agent2.conf" <<EOF
# OpsAny 托管配置，升级/覆盖前请确认（安装脚本会备份为 .bak.<时间戳>）
Server=127.0.0.1
ServerActive=127.0.0.1
Hostname=Zabbix server
Include=/etc/zabbix/zabbix_agent2.conf.d/*.conf
EOF

cat > "/tmp/${PKG}/systemd/zabbix-agent2.service" <<EOF
[Unit]
Description=Zabbix Agent 2 (OpsAny)
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/sbin/zabbix_agent2 -c /etc/zabbix/zabbix_agent2.conf
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

cat > "/tmp/${PKG}/MANIFEST" <<EOF
package_code=zabbix-agent
package=zabbix-agent2
version=${ZBX_VERSION}
arch=${ARCH}
libc=musl-static
build_host=$(uname -m)
cross=${CROSS}
build_time=$(date -u +%Y-%m-%dT%H:%M:%SZ)
sha256=$(sha256sum "/tmp/${PKG}/sbin/zabbix_agent2" | awk "{print \$1}")
EOF

cd /tmp && tar czf "/out/${PKG}.tar.gz" "${PKG}"
echo "  => /out/${PKG}.tar.gz ($(stat -c %s "/out/${PKG}.tar.gz") bytes)"
'
done

log "==== 产物 ===="
ls -lh "${OUT_DIR}"/*.tar.gz
