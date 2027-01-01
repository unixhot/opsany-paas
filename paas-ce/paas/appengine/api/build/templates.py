# -*- coding: utf-8 -*-
"""
应用运行模板。

和老 PaaSAgent 的对应关系（同一件事的两种形态）：

    paasagent/etc/build/virtualenv/build   →  Dockerfile
    paasagent/etc/templates/uwsgi.ini      →  docker/app-uwsgi.ini
    paasagent/etc/templates/supervisord.conf → docker/supervisord.conf + docker/entrypoint.sh
    paasagent 容器内的 nginx               →  删除，openresty 直连

模板只在应用仓库里**没有** Dockerfile 时才使用（惰性生成），
所以已有自己 Dockerfile 的应用完全不受影响。
"""

# ----------------------------------------------------------------------
# Python
# ----------------------------------------------------------------------
PY_DOCKERFILE = """# 由 OpsAny 应用引擎生成（仓库内没有 Dockerfile 时使用）
FROM {{base_image}}

ENV PYTHONUNBUFFERED=1 \\
    PYTHONDONTWRITEBYTECODE=1 \\
    PIP_NO_CACHE_DIR=1 \\
    TZ=Asia/Shanghai

WORKDIR /app

# 内网无外网 pypi 时，构建时传 --build-arg PIP_INDEX_URL=<私有源>
ARG PIP_INDEX_URL=
ARG PIP_TRUSTED_HOST=
ARG PIP_EXTRA_INDEX_URL=

# supervisor 只用 apt 装的那份。
# python:3.12-slim 没有 pkg_resources，用 pip 装 supervisor 会覆盖
# /usr/bin/supervisord，容器启动即 ModuleNotFoundError。
# 同理，应用自己的 requirements.txt 里也不能出现 supervisor。
# 注意：base_image 必须是 Debian 系（slim / bookworm），alpine 没有 apt-get。
RUN apt-get update \\
    && apt-get install -y --no-install-recommends supervisor \\
    && rm -rf /var/lib/apt/lists/*

COPY . /app

RUN if [ -n "$PIP_INDEX_URL" ]; then \\
        pip install -i "$PIP_INDEX_URL" \\
            ${PIP_TRUSTED_HOST:+--trusted-host "$PIP_TRUSTED_HOST"} \\
            ${PIP_EXTRA_INDEX_URL:+--extra-index-url "$PIP_EXTRA_INDEX_URL"} \\
            -r /app/requirements.txt; \\
    elif [ -f /app/requirements.txt ]; then \\
        pip install -r /app/requirements.txt; \\
    fi

RUN mkdir -p /app/logs /app/data /etc/supervisord.d \\
    && cp /app/docker/supervisord.conf /etc/supervisord.conf \\
    && chmod +x /app/docker/entrypoint.sh

EXPOSE {{container_port}}

# entrypoint 按 IS_USE_CELERY / IS_USE_CELERY_BEAT 生成 program 段后 exec supervisord
CMD ["/app/docker/entrypoint.sh"]
"""

PY_SUPERVISORD_CONF = """; 由 OpsAny 应用引擎生成
; 只做容器内的进程托管：gunicorn / celery worker / celery beat
[unix_http_server]
file=/var/run/supervisor.sock
chmod=0700

[supervisord]
logfile=/app/logs/supervisord.log
logfile_maxbytes=20MB
logfile_backups=3
loglevel=info
pidfile=/var/run/supervisord.pid
nodaemon=true
minfds=1024
minprocs=200

[rpcinterface:supervisor]
supervisor.rpcinterface_factory = supervisor.rpcinterface:make_main_rpcinterface

[supervisorctl]
serverurl=unix:///var/run/supervisor.sock

[include]
files = /etc/supervisord.d/*.ini
"""

PY_ENTRYPOINT_SH = """#!/bin/sh
# 由 OpsAny 应用引擎生成。
#
# 职责：按运行时的 IS_USE_CELERY / IS_USE_CELERY_BEAT 裁剪 supervisor 的
# program 段，然后 exec supervisord 接管所有子进程。
#
# 为什么不把 program 段写死在镜像里：这两个开关是部署时勾的，写死就意味着
# 改开关要重新构建镜像。生成的配置让「镜像固定 + 运行时按需拉起」两者兼得，
# 同时保留 supervisor 的自动重启能力（start.sh 那种 `&` + wait 做不到）。
set -eu

: "${PORT:=8080}"
: "${APP_MODULE:=wsgi:application}"
: "${GUNICORN_WORKERS:=4}"
: "${CELERY_CONCURRENCY:=8}"
: "${CELERY_APP:=config}"
# 注意：这里**不给** DJANGO_SETTINGS_MODULE 设默认值。
# 平台的 program 会把 environment 原样传给进程，一旦设了 config.prod
# 就会压住应用自己 wsgi.py / celery.py 里的 os.environ.setdefault，
# 导致 ModuleNotFoundError（不同项目的 settings 模块名千差万别）。
# 只有在用户显式配了这个环境变量时，才注入给 celery / beat。
SETTINGS_ENV=""
if [ -n "${DJANGO_SETTINGS_MODULE:-}" ]; then
    SETTINGS_ENV="environment=DJANGO_SETTINGS_MODULE=${DJANGO_SETTINGS_MODULE}"
fi

CONF_DIR=/etc/supervisord.d
mkdir -p "$CONF_DIR" /app/logs

cat > "$CONF_DIR/app.ini" <<EOF
[program:app]
command=gunicorn ${APP_MODULE} -b 0.0.0.0:${PORT} -w ${GUNICORN_WORKERS} --access-logfile - --error-logfile -
directory=/app
autostart=true
autorestart=true
startsecs=5
startretries=3
stopsignal=QUIT
stopwaitsecs=30
stopasgroup=true
killasgroup=true
redirect_stderr=true
stdout_logfile=/dev/stdout
stdout_logfile_maxbytes=0
EOF

if [ "${IS_USE_CELERY:-0}" = "1" ]; then
    cat > "$CONF_DIR/celery.ini" <<EOF
[program:celery]
command=python3 -m celery --app ${CELERY_APP} worker -l INFO -c ${CELERY_CONCURRENCY} --max-tasks-per-child=200
directory=/app
autostart=true
autorestart=true
startsecs=10
startretries=3
stopsignal=QUIT
stopwaitsecs=30
stopasgroup=true
killasgroup=true
redirect_stderr=true
stdout_logfile=/dev/stdout
stdout_logfile_maxbytes=0
${SETTINGS_ENV}
EOF

    if [ "${IS_USE_CELERY_BEAT:-0}" = "1" ]; then
        cat > "$CONF_DIR/celery-beat.ini" <<EOF
[program:celery-beat]
command=python3 -u -m celery --app ${CELERY_APP} beat -l INFO
directory=/app
autostart=true
autorestart=true
startsecs=10
startretries=3
stopsignal=QUIT
stopwaitsecs=30
stopasgroup=true
killasgroup=true
redirect_stderr=true
stdout_logfile=/dev/stdout
stdout_logfile_maxbytes=0
${SETTINGS_ENV}
EOF
    fi
fi

echo "[entrypoint] supervisor programs: $(ls $CONF_DIR | tr '\\n' ' ')"
echo "[entrypoint] IS_USE_CELERY=${IS_USE_CELERY:-0} IS_USE_CELERY_BEAT=${IS_USE_CELERY_BEAT:-0}"
exec supervisord -c /etc/supervisord.conf
"""

PY_UWSGI_INI = """; 由 OpsAny 应用引擎生成，仅在需要 uwsgi 时参考
[uwsgi]
http = 0.0.0.0:{{container_port}}
wsgi-file = {{wsgi_file}}
master = true
processes = {{processes}}
"""

# ----------------------------------------------------------------------
# Go
# ----------------------------------------------------------------------
GO_DOCKERFILE = """# 由 OpsAny 应用引擎生成（仓库内没有 Dockerfile 时使用）
FROM {{go_builder_image}} AS builder

WORKDIR /src

COPY go.mod go.sum* ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags "-s -w" -o /out/app .

FROM {{go_runtime_image}}
# 运行时统一用开发框架的 Debian 系镜像（不用 alpine）：musl 与 glibc 的差异
# 在接入 CGO 依赖或系统工具时很容易踩到，统一底座可以省掉这类问题。
RUN apt-get update \\
    && apt-get install -y --no-install-recommends ca-certificates tzdata curl \\
    && rm -rf /var/lib/apt/lists/* \\
    && ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime

WORKDIR /app
COPY --from=builder /out/app /app/app
RUN mkdir -p /app/logs /app/data

EXPOSE {{container_port}}
CMD ["/app/app"]
"""

# ----------------------------------------------------------------------
# 公共
# ----------------------------------------------------------------------
DOCKERIGNORE = """.git
.gitignore
.svn
.idea
.vscode
__pycache__
*.pyc
*.pyo
*.log
.venv
venv
node_modules
logs
data
*.tar
*.tar.gz
*.zip
"""

APP_YML = """# 由 OpsAny 应用引擎生成，平台部署时读取
app_code: {{app_code}}
language: {{language}}

# 容器内应用监听的端口；openresty 会把 /{{prefix}}/<code>/ 转发到这里
container_port: {{container_port}}

# 健康检查路径（相对于应用根路径）
health_path: {{health_path}}

# 部署前执行的数据库迁移命令；留空表示跳过
migrate_cmd: "{{migrate_cmd}}"

runtime:
  app_module: wsgi:application
  celery_app: config
"""

TEMPLATES = {
    "python": {
        "Dockerfile": PY_DOCKERFILE,
        "docker/entrypoint.sh": PY_ENTRYPOINT_SH,
        "docker/supervisord.conf": PY_SUPERVISORD_CONF,
        ".dockerignore": DOCKERIGNORE,
        "app.yml": APP_YML,
    },
    "go": {
        "Dockerfile": GO_DOCKERFILE,
        ".dockerignore": DOCKERIGNORE,
        "app.yml": APP_YML,
    },
}

# 运行时基础镜像统一用开发框架那份 Debian 系镜像，不再使用 alpine。
# Go 的构建镜像仍然需要 golang（只用于编译，不进最终产物），同样用 Debian 版。
DEFAULT_BASE_IMAGE = "python:3.12.14-slim-bookworm"
DEFAULT_GO_BUILDER_IMAGE = "golang:1.22"
DEFAULT_GO_RUNTIME_IMAGE = "python:3.12.14-slim-bookworm"


def detect_runtime(app_lang, repo_files=None):
    """判断应用运行时。

    优先看仓库里的真实文件，而不是「创建应用时选的语言」：
    开发框架同时支持 Python 和 Go，语言选错会直接套错一整套模板
    （Dockerfile、启动方式、migrate 命令），而这个问题在部署前完全看不出来。

    判断顺序按信号强度，不要反过来：
      1. go.mod / go.sum                        -> go（Python 项目不会有）
      2. manage.py / wsgi.py / asgi.py          -> python
      3. requirements.txt / Pipfile / pyproject -> python
      4. 都没有时才回退到创建应用时选的 app_lang
    """
    files = set(repo_files or ())
    if any(f == "go.mod" or f.endswith("/go.mod") for f in files):
        return "go"
    if any(f in ("manage.py", "wsgi.py", "asgi.py") for f in files):
        return "python"
    if any(f in ("requirements.txt", "Pipfile", "pyproject.toml") for f in files):
        return "python"

    lang = (app_lang or "").lower()
    if lang.startswith("go") or lang in ("golang", "go1"):
        return "go"
    return "python"


def build_vars(bk_app, mode, deploy_config, repo_files=None):
    from api.constants import CONTAINER_PORT_DEFAULT, HEALTH_PATH_DEFAULT, MODE_TEST

    container_port = deploy_config.get("container_port") or CONTAINER_PORT_DEFAULT
    health_path = deploy_config.get("health_path") or HEALTH_PATH_DEFAULT
    prefix = "t" if mode == MODE_TEST else "o"

    migrate_cmd = deploy_config.get("migrate_cmd")
    if migrate_cmd is None:
        migrate_cmd = ("python3 manage.py migrate --noinput"
                       if detect_runtime(bk_app.app_lang, repo_files) == "python" else "")

    return {
        "app_code": bk_app.app_code,
        "language": detect_runtime(bk_app.app_lang, repo_files),
        "container_port": str(container_port),
        "health_path": health_path,
        "migrate_cmd": migrate_cmd,
        "prefix": prefix,
        "base_image": deploy_config.get("base_image") or DEFAULT_BASE_IMAGE,
        "go_builder_image": deploy_config.get("go_builder_image") or DEFAULT_GO_BUILDER_IMAGE,
        "go_runtime_image": deploy_config.get("go_runtime_image") or DEFAULT_GO_RUNTIME_IMAGE,
        "wsgi_file": deploy_config.get("wsgi_file") or "wsgi.py",
        "processes": str(deploy_config.get("processes") or 4),
    }


def _render(text, variables):
    for key, value in variables.items():
        text = text.replace("{{%s}}" % key, str(value))
    return text


def render_into(target_dir, bk_app, mode, deploy_config, repo_files=None):
    """把模板渲染到指定目录，返回生成的文件列表。

    repo_files 是仓库里的文件相对路径列表，用来识别真实运行时；
    不传时退回按 app_lang 判断（兼容调用方）。
    """
    import os

    runtime = detect_runtime(bk_app.app_lang, repo_files)
    variables = build_vars(bk_app, mode, deploy_config, repo_files)
    created = []

    for rel_path, template in TEMPLATES[runtime].items():
        abs_path = os.path.join(target_dir, rel_path)
        parent = os.path.dirname(abs_path)
        if parent and not os.path.isdir(parent):
            os.makedirs(parent)
        with open(abs_path, "w", encoding="utf-8") as f:
            f.write(_render(template, variables))
        if rel_path.endswith(".sh"):
            os.chmod(abs_path, 0o755)
        created.append(rel_path)
    return created


def render_templates(bk_app, mode, deploy_config, target_dir=None, repo_files=None):
    """渲染到临时目录（调用方负责清理），返回本地目录路径"""
    import tempfile

    target = target_dir or tempfile.mkdtemp(prefix="opsany-appctx-")
    render_into(target, bk_app, mode, deploy_config, repo_files)
    return target
