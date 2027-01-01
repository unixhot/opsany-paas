# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
SERVER_CATEGORY_CHOICES = [('tapp', 'App测试环境'), ('app', 'App正式环境'), ]

# ============================================================
# 主机类型（4.1 容器化改造）
#   agent : 老的 PaaSAgent（保留，老用户继续使用）
#   ssh   : Linux 主机，通过 SSH 执行 docker 命令
#   k8s   : Kubernetes 集群（代码就绪，默认不开放）
# ============================================================
HOST_TYPE_AGENT = 'agent'
HOST_TYPE_SSH = 'ssh'
HOST_TYPE_K8S = 'k8s'

HOST_TYPE_CHOICES = [
    (HOST_TYPE_AGENT, 'PaaSAgent'),
    (HOST_TYPE_SSH, 'SSH 主机'),
    (HOST_TYPE_K8S, 'Kubernetes'),
]

# 主机可用状态
HOST_STATUS_UNKNOWN = 'unknown'
HOST_STATUS_OK = 'ok'
HOST_STATUS_ERROR = 'error'
HOST_STATUS_CHOICES = [
    (HOST_STATUS_UNKNOWN, '未检测'),
    (HOST_STATUS_OK, '可用'),
    (HOST_STATUS_ERROR, '异常'),
]

# 实例状态
INSTANCE_STATUS_DEPLOYING = 'deploying'
INSTANCE_STATUS_RUNNING = 'running'
INSTANCE_STATUS_STOPPED = 'stopped'
INSTANCE_STATUS_FAILED = 'failed'
INSTANCE_STATUS_CHOICES = [
    (INSTANCE_STATUS_DEPLOYING, '部署中'),
    (INSTANCE_STATUS_RUNNING, '运行中'),
    (INSTANCE_STATUS_STOPPED, '已停止'),
    (INSTANCE_STATUS_FAILED, '失败'),
]

# 认证方式
AUTH_TYPE_PASSWORD = 'password'
AUTH_TYPE_KEY = 'key'
AUTH_TYPE_CHOICES = [
    (AUTH_TYPE_PASSWORD, '密码'),
    (AUTH_TYPE_KEY, 'SSH 私钥'),
]

# 应用模式
MODE_TEST = 'test'
MODE_PROD = 'prod'

# ============================================================
# 构建方式（4.1 容器化改造）
#   build  : 平台在目标主机上 docker build（需要能访问依赖源）
#   import : 本地/CI 构建好镜像后导入（docker load），解决内网无 pypi 源
#   image  : 直接使用镜像仓库里已有的 tag（连构建都跳过）
# ============================================================
BUILD_MODE_BUILD = 'build'
BUILD_MODE_IMPORT = 'import'
BUILD_MODE_IMAGE = 'image'

BUILD_MODE_CHOICES = [
    (BUILD_MODE_BUILD, '平台构建镜像'),
    (BUILD_MODE_IMPORT, '导入手工构建的镜像'),
    (BUILD_MODE_IMAGE, '直接使用已有镜像'),
]

# 老 PaaSAgent 只支持平台构建
AGENT_SUPPORTED_BUILD_MODES = (BUILD_MODE_BUILD, )
SSH_SUPPORTED_BUILD_MODES = (BUILD_MODE_BUILD, BUILD_MODE_IMPORT, BUILD_MODE_IMAGE)
# K8s 无法 docker load，只能从仓库拉取
K8S_SUPPORTED_BUILD_MODES = (BUILD_MODE_IMPORT, BUILD_MODE_IMAGE)

# ============================================================
# 部署阶段（事件日志里逐阶段输出，便于前端展示进度）
# ============================================================
STAGE_PREPARE = 'prepare'
STAGE_BUILD = 'build'
STAGE_MIGRATE = 'migrate'
STAGE_STOP = 'stop'
STAGE_RUN = 'run'
STAGE_ROUTE = 'route'
STAGE_HEALTH = 'health'
STAGE_DONE = 'done'

STAGE_LABELS = {
    STAGE_PREPARE: '准备',
    STAGE_BUILD: '准备镜像',
    STAGE_MIGRATE: '数据库迁移',
    STAGE_STOP: '停止旧实例',
    STAGE_RUN: '启动新实例',
    STAGE_ROUTE: '更新路由',
    STAGE_HEALTH: '健康检查',
    STAGE_DONE: '完成',
}

# ============================================================
# 容器运行时约定
# ============================================================
# 容器内应用监听的默认端口；应用可在 app.yml 里用 container_port 覆盖
CONTAINER_PORT_DEFAULT = 8080

# 主机上存放应用数据/日志的默认目录（镜像、日志、数据都落在这里）
# 单独放一份常量，避免 model default 变更引发迁移
DEFAULT_DATA_ROOT = '/data/opsany/apps'

# 宿主机端口池（绑内网 IP，只放通 paas 主机访问）
PORT_RANGE_START = 17000
PORT_RANGE_END = 17999
# 测试环境占用 17000-17499，正式环境占用 17500-17999，便于按段做防火墙策略
PORT_RANGE_TEST_END = 17499

# 容器名前缀：opsany-app-<app_code>-<mode>
CONTAINER_NAME_PREFIX = 'opsany-app'

# 镜像名前缀：<registry>/opsany-app/<app_code>:<tag>
IMAGE_NAME_PREFIX = 'opsany-app'

# 每个应用保留的历史镜像 tag 数量
IMAGE_KEEP_TAGS = 3

# 健康检查默认路径
HEALTH_PATH_DEFAULT = '/healthz'

# 入口 nginx 配置里由 appengine 维护的标记块
NGINX_BLOCK_TEST_BEGIN = '# BEGIN OPSANY_APP_TEST_ROUTES (managed by appengine, do not edit)'
NGINX_BLOCK_TEST_END = '# END OPSANY_APP_TEST_ROUTES'
NGINX_BLOCK_PROD_BEGIN = '# BEGIN OPSANY_APP_PROD_ROUTES (managed by appengine, do not edit)'
NGINX_BLOCK_PROD_END = '# END OPSANY_APP_PROD_ROUTES'

