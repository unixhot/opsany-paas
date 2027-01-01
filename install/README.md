# 安装目录介绍

install是OpsAny社区版的安装脚本存放目录，安装脚本会进行系统初始化，并使用Docker启动所有服务。

## 安装脚本介绍

- paas-install.sh：用来安装PaaS平台，注意，仅安装PaaS平台，没有任何运维应用平台。

- saas-base-install.sh：用来安装OpsAny社区版，除了监控外的所有平台。

- saas-monitor-install.sh：用来安装OpsAny社区版的监控平台，因为监控平台依赖ElasticSearch等服务，需要部署主机至少具有8G内存。

- uninstall.sh：卸载脚本，注意：会删除掉本机的所有容器，所以OpsAny部署需要一个干净的独立的主机。
- zabbix-update.sh：Zabbix 单独的升级脚本。跨大版本（6.0 / 7.0 -> 8.0）升级需要先备份 zabbix 数据库、
  由新 server 完成数据库 schema 升级，升级后还要人工核对模板、告警介质、受控主机的 agent，
  因此**不再放在 opsany-ce-update.sh 里自动执行**，请按阶段单独运行，具体见 ./zabbix-update.sh --help。
- agent-plugins-init.sh：**Agent 插件包初始化（手工执行）**。平台先安装、后放置 Agent 与插件包，
  安装/升级脚本执行时 uploads/agent 往往还是空的，自动跑只会空转，所以改为人工触发，
  见下面「Agent 插件包初始化」一节。
- MongoDB 文件句柄上限：`docker run` 不给 `--ulimit` 时容器只继承 dockerd 默认的 1024，
  MongoDB 会被 WiredTiger 的数据文件 + 索引文件 + 连接把句柄吃满，然后
  `EMFILE -> WT_PANIC -> Got signal 6` 崩溃，应用侧看到的是
  `pymongo.errors.AutoReconnect: connection closed`、页面 500。
  新装环境由 paas-install.sh 显式带上 `--ulimit nofile=64000:64000`；
  存量环境升级执行 `./opsany-ce-update.sh mongodb 4.4.1-bionic` 重建 MongoDB 容器（带 ulimit，数据卷不变）。

## Zabbix 说明

Zabbix 不再随 OpsAny 一起安装：`base` / `ops` / `all` / `monitor` 都只安装 Prometheus 监控栈。
原因是 zabbix-server + web + mysql 常驻内存较高，且数据库初始化、模板与告警需要人工介入，
统一由脚本装完并不稳妥。

需要 Zabbix 时单独执行：

```
./zabbix-install.sh 8.0            # 安装 zabbix-server / web / agent2
./saas-ce-install.sh zabbix_add    # 在 OpsAny 侧完成数据接入（监控面板数据源）
```

升级用 `./zabbix-update.sh`，见上面的脚本说明。

## Agent 插件包初始化（手工）

Agent 与插件包是在 OpsAny 平台安装**之后**才放进 `uploads/agent/<code>/<version>/` 的。
安装脚本执行时这些文件还不存在，所以安装流程**不再自动执行**插件初始化；
升级时插件包也可能还没换新，同样不自动执行。

安装完成后、以及每次更新 Agent 插件包之后，手工执行一次：

```
cd /data/opsany/install
./agent-plugins-init.sh              # 社区版
./agent-plugins-init.sh --edition=ee # 企业版
```

脚本做的事（幂等，可重复执行）：

1. 解压/校验离线包，把历史布局的文件补位到标准布局；
2. 按 `deploy/agent-plugins` 对齐插件安装脚本；
3. 按 `uploads/agent` 下的真实文件补齐管控平台的插件台账；
4. 按上线门槛体检（缺文件、版本不一致会直接报出来）。

执行完到「管控平台 → 插件管理」确认插件版本与上线状态即可。

## 目录介绍

- conf：部署需要的配置文件存放位置

- init：部署时需要的初始化数据目录。

- uploads：此目录存放离线官方文档，和平台图片和图标等，部署时会移动到安装目录下，存放用户上传的数据。

- opsany-xxx：所有以“opsany-”开头的目录是各个服务Docker镜像的构建目录，官方使用的镜像，均使用目录下的Dockerfile进行构建。如果需要部署在ARM CPU的主机上，需要重新构建镜像。

## 国产信创支持

如果您需要部署在国产化的主机和操作系统上，请联系我们进行商业支持。
