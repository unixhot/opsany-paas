# OpsAny资源纳管测试

该目录存放OpsAny在资源纳管时用到的测试脚本，测试脚本通过启动不同操作系统的容器进行纳管验证测试，也可以用于其它的测试途径。

- 所有测试容器的用户名：root  密码： 123456.coM，请勿用于生产环境。

## 目录说明

- `ubuntu-*` / `rockylinux-*` / `almalinux-*`：按发行版分目录的 Dockerfile 单机测试镜像，`opsany-test.sh` 用 `docker run` 逐个拉起，仅开放 22 端口、无 systemd。
- `test-import.xlsx`：资源纳管导入测试用表格。
- **`opsany-os-lab/`（推荐）**：Docker Compose 版多发行版实验室，单机模拟 **19 种** Linux 发行版，每台均为 systemd 主机（可 `systemctl start/restart`），并开放 22 / 8888 / 9100 / 10050 四端口用于纳管与采集链路测试。含国内镜像源预拉脚本、初始化脚本与验证脚本。使用前请先阅读 [opsany-os-lab/README.md](opsany-os-lab/README.md)。

> 两套方案可并存，互不影响。`opsany-os-lab` 的测试容器密码为 `Opsany@2026`（见该目录 `.env.example`），与上方旧方案的 `123456.coM` 不同。
