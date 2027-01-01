## opsany-mcp-server 工具详细文档

> **适用版本**：opsany-mcp-server 2.3.x（工具集随平台授权版本变化）
> **最后更新**：2026-10
> 本文为背景资料，**与 [SKILL.md](../SKILL.md) 冲突时以 SKILL.md 为准**。

## 工具名索引

> 按工具名查小节；SKILL.md 里的工具名均可在此定位。`未注册` 表示服务端已实现但未加入工具列表。

| 工具名 | 小节 | 说明 |
|---|---|---|
| `opsany_cmdb_api_resources` | 1.1 | 获取全部资源模型信息 |
| `opsany_cmdb_get_resource_fields` | 1.2 | 获取指定资源字段信息 |
| `opsany_cmdb_get_resource` | 1.3 | 获取资源仓库数据 |
| `opsany_cmdb_get_resource_link_inst_fields_and_count` | 1.4 | 获取资源关联关系字段与实例总数 |
| `opsany_cmdb_get_resource_link_inst_list` | 1.5 | 获取资源关联关系实例列表 |
| `opsany_cmdb_get_can_add_link_inst_list` | 1.6 | 获取可添加的关联关系数据列表 |
| `opsany_cmdb_resource_add_link_inst` | 1.7 | 添加资源关联关系数据 |
| `opsany_cmdb_resource_remove_link_inst` | 1.8 | 移除资源关联关系数据 |
| `opsany_cmdb_create_resource` | 1.9 | 创建资源实例 |
| `opsany_cmdb_update_resource` | 1.10 | 更新资源实例 |
| `opsany_cmdb_delete_resource` | 1.11 | 删除资源实例 |
| `opsany_cmdb_get_model_group` | 1.12 | 获取资源模型分组 |
| `opsany_cmdb_get_model` | 1.13 | 获取资源模型列表 |
| `opsany_cmdb_create_model` | 1.14 | 创建资源模型 |
| `opsany_cmdb_update_model` | 1.15 | 修改资源模型 |
| `opsany_cmdb_delete_model` | 1.16 | 删除资源模型 |
| `opsany_cmdb_create_model_fields` | 1.17 | 创建资源模型字段 |
| `opsany_cmdb_update_model_field` | 1.18 | 修改资源模型字段 |
| `opsany_cmdb_delete_model_field` | 1.19 | 删除资源模型字段 |
| `opsany_cmdb_resource_auth_get` | 1.20 | 获取资源授权策略 |
| `opsany_cmdb_resource_auth_create` | 1.21 | 创建资源授权策略 |
| `opsany_cmdb_resource_auth_update` | 1.22 | 更新资源授权策略 |
| `opsany_cmdb_resource_auth_delete` | 1.23 | 删除资源授权策略 |
| `opsany_cmdb_resource_auth_bind_user` | 1.24 | 资源授权策略绑定用户 |
| `opsany_cmdb_resource_auth_user_bind_get` | 1.25 | 获取用户或用户组绑定的权限策略 |
| `opsany_cmdb_resource_auth_user_bind` | 1.26 | 普通用户绑定资源授权策略 |
| `opsany_cmdb_resource_auth_user_unbind` | 1.27 | 普通用户解绑资源授权策略 |
| `opsany_rbac_get_or_search_all_user` | 2.1 | 获取全部用户信息 |
| `opsany_rbac_get_my_user_info` | 2.2 | 获取当前用户信息 |
| `opsany_rbac_create_user` | 2.3 | 创建用户 |
| `opsany_rbac_update_user` | 2.4 | 更新用户信息 |
| `opsany_rbac_delete_user` | 2.5 | 删除用户 |
| `opsany_monitor_alert_info` | 3.1 | 获取实例告警信息 |
| `opsany_prom_alert_info` | 4.1 | 获取应用监控告警 |
| `opsany_event_alert_info` | 5.1 | 获取事件中心告警 |
| `opsany_workbench_work_order_inst` | 6.1 | 获取工单列表 |
| `opsany_workbench_work_order_folder` | 6.2 | 获取服务分类 ⚠️未注册 |
| `opsany_workbench_work_order_temp` | 6.3 | 获取服务目录/模板 |
| `opsany_workbench_work_order_submit` | 6.4 | 提交工单 |
| `opsany_job_get_tool_market_list` | 7.1 | 获取工具市场列表 |
| `opsany_job_get_job_list` | 7.2 | 获取作业列表 |
| `opsany_job_get_script_list` | 7.3 | 获取脚本列表 |
| `opsany_job_run_job_by_id` | 7.4 | 根据 ID 执行作业 |
| `opsany_job_run_script_by_id` | 7.5 | 根据 ID 执行脚本 |
| `opsany_job_run_script_by_script` | 7.6 | 根据脚本内容执行脚本 ⚠️未注册 |
| `opsany_job_get_run_result_by_log_id` | 7.7 | 获取执行结果 |
| `opsany_job_create_script_library` | 7.8 | 创建脚本到脚本仓库 |
| `opsany_control_get_managed_host_list` | 8.1 | 获取纳管主机列表 |
| `opsany_control_get_controller_list` | 8.2 | 获取控制器列表 |
| `opsany_control_get_host_group_list` | 8.3 | 获取主机分组列表 |
| `opsany_control_get_zabbix_list` | 8.4 | 获取 Zabbix 监控列表 |
| `opsany_control_get_prometheus_list` | 8.5 | 获取 Prometheus 监控列表 |
| `opsany_control_get_dashboard_list` | 8.6 | 获取监控大屏列表 |
| `opsany_control_get_zabbix_temp_list` | 8.7 | 获取 Zabbix 模板列表 |
| `opsany_control_create_host` | 8.8 | 创建纳管主机 |
| `opsany_control_get_ip_manager_group` | 8.9 | 获取 IP 地址管理分组 |
| `opsany_control_get_ip_manager_options` | 8.10 | 获取子网基础数据 |
| `opsany_control_get_ip_manager_subnet` | 8.11 | 获取子网列表 / 详情 |
| `opsany_control_create_ip_manager_subnet` | 8.12 | 创建子网 |
| `opsany_control_update_ip_manager_subnet` | 8.13 | 修改子网 |
| `opsany_control_delete_ip_manager_subnet` | 8.14 | 删除子网 |
| `opsany_control_scan_ip_manager_subnet` | 8.15 | 发起 / 停止子网扫描 |
| `opsany_control_get_ip_manager_subnet_scan` | 8.16 | 获取子网扫描状态 |
| `opsany_control_get_ip_manager_address` | 8.17 | 获取 IP 地址列表 / 详情 |
| `opsany_kbase_read_kbase_list` | 9.1 | 获取知识库列表 |
| `opsany_kbase_read_kbase_article` | 9.2 | 获取知识库文章 |

### 1. CMDB（配置管理数据库）接口

#### 1.1 获取全部资源模型信息（`opsany_cmdb_api_resources`）
**接口名称**：`opsany_cmdb_api_resources`
**功能描述**：获取平台中全部资源模型信息，包括资源类型名称、资源类型标识、资源分组名称等。若未传 `output=extend`，则不会返回"资源实例总数"和"字段总数"。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **output** | String | 否 | `""` | 若需获取资源实例总数与字段总数，请传 `"extend"`；否则留空。 |
| **limit** | Integer | 否 | `100` | 返回的资源模型数量上限。 |
| **resource_type** | String | 否 | `zc,zz,yw,gl` | 资源模型类型：`zc`(资产) `zz`(组织) `yw`(业务) `gl`(其他)，支持多选。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.2 获取指定资源字段信息（`opsany_cmdb_get_resource_fields`）
**接口名称**：`opsany_cmdb_get_resource_fields`
**功能描述**：获取指定资源模型的字段定义详情（如字段类型、配置）。在创建/修改数据前，必须调用此接口拉取字段信息以符合校验规则。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | - | 资源类型标识（Code）。 |
| **field_type** | String | 否 | `01` | 字段类型过滤：`0`(普通) `1`(连接) `2`(从属)，支持组合如 `012`。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.3 获取资源仓库数据（`opsany_cmdb_get_resource`）
**接口名称**：`opsany_cmdb_get_resource`
**功能描述**：分页查询资源仓库中的具体实例数据。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | - | 资源类型标识（必填）。 |
| **resource_id** | String | 否 | - | 资源 ID，精准查询单条数据。 |
| **search** | String | 否 | - | 搜索关键词，用于模糊匹配。 |
| **link_data** | String | 否 | - | 是否获取连接关系数据。 |
| **fields** | String | 否 | 前8个字段 | 指定返回的字段列表，多个用逗号分隔；显示全部传 `"all"`。 |
| **page** | Integer | 否 | `1` | 页码。 |
| **limit** | Integer | 否 | `20` | 每页数量。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.4 获取资源关联关系字段与实例总数（`opsany_cmdb_get_resource_link_inst_fields_and_count`）
**接口名称**：`opsany_cmdb_get_resource_link_inst_fields_and_count`
**功能描述**：获取某一资源的所有关联关系字段和实例总数，包括从属关系上下级关系（`is_relationship_field=1`，父模型数据与子模型数据）和关联关系（`is_relationship_field=2`）。支持查询某一实例下的子数据，如查询可用区 A 下有哪些资源、机柜 rack1 下有多少物理机、集群 cluster1 有多少节点。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | Integer | **是** | - | 资源 ID。 |
| **current** | Integer | 否 | `1` | 页码，打开第几页。 |
| **pageSize** | Integer | 否 | `20` | 页数，每页多少条。 |
| **search_type** | String | 否 | - | 搜索字段。 |
| **search_data** | String | 否 | - | 搜索数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

**返回说明**：返回中文表头的 `columns` + `rows` 结构，按三类分组：

- `parent`：从属关系父模型实例数据（字段标识、名称、类型、实例数量 `count`）。
- `link`：关联关系实例数据。
- `children`：从属关系子模型实例数据。

> 每个分组的 `type` 字段表示关联关系类型：`1` 从属、`2` 连接。

#### 1.5 获取资源关联关系实例列表（`opsany_cmdb_get_resource_link_inst_list`）
**接口名称**：`opsany_cmdb_get_resource_link_inst_list`
**功能描述**：资源平台，获取资源仓库某一数据的指定关联关系字段数据列表，包括 `opsany_cmdb_get_resource_fields` 接口中 `is_relationship_field=2` 的字段。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | Integer | **是** | - | 资源 ID。 |
| **field_code** | String | **是** | - | 关联关系字段（需为 `is_relationship_field=2` 的字段）。 |
| **current** | Integer | 否 | `1` | 页码，打开第几页。 |
| **pageSize** | Integer | 否 | `20` | 页数，每页多少条。 |
| **search_type** | Integer | 否 | - | 搜索字段。 |
| **search_data** | Integer | 否 | - | 搜索数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |
| **search** | String | 否 | - | 搜索关键词（可选），按关联实例名称模糊搜索。 |

#### 1.6 获取可添加的关联关系数据列表（`opsany_cmdb_get_can_add_link_inst_list`）
**接口名称**：`opsany_cmdb_get_can_add_link_inst_list`
**功能描述**：资源平台，添加资源的关联关系字段数据时，拉取指定关联关系字段的待添加数据列表（拉取关联关系对端模型数据，已过滤添加过的数据），包括 `opsany_cmdb_get_resource_fields` 接口中 `is_relationship_field=2` 的字段。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | Integer | **是** | - | 资源 ID。 |
| **field_code** | String | **是** | - | 关联关系字段（需为 `is_relationship_field=2` 的字段）。 |
| **current** | Integer | 否 | `1` | 页码，打开第几页。 |
| **pageSize** | Integer | 否 | `20` | 页数，每页多少条。 |
| **search_type** | Integer | 否 | - | 搜索字段。 |
| **search_data** | Integer | 否 | - | 搜索数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |
| **search** | String | 否 | - | 搜索关键词（可选），按待添加实例名称模糊搜索。 |

#### 1.7 添加资源关联关系数据（`opsany_cmdb_resource_add_link_inst`）
**接口名称**：`opsany_cmdb_resource_add_link_inst`
**功能描述**：资源平台，资源仓库给指定数据添加关联关系字段数据，`opsany_cmdb_get_resource_fields` 接口中 `is_relationship_field=2` 的字段为关联关系，使用该工具操作。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | Integer | **是** | - | 资源 ID。 |
| **model_code** | String | **是** | - | 资源类型。 |
| **field_code** | String | **是** | - | 关联关系字段（需为 `is_relationship_field=2` 的字段）。 |
| **target_code_list** | Array | **是** | - | 目标实例 ID 列表，例如 `[10, 11, 12]`。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.8 移除资源关联关系数据（`opsany_cmdb_resource_remove_link_inst`）
**接口名称**：`opsany_cmdb_resource_remove_link_inst`
**功能描述**：资源平台，资源仓库给指定数据移除关联关系字段数据，`opsany_cmdb_get_resource_fields` 接口中 `is_relationship_field=2` 的字段为关联关系，使用该工具操作。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | Integer | **是** | - | 资源 ID。 |
| **model_code** | String | **是** | - | 资源类型。 |
| **field_code** | String | **是** | - | 关联关系字段（需为 `is_relationship_field=2` 的字段）。 |
| **target_code_list** | Array | **是** | - | 目标实例 ID 列表，例如 `[10, 11, 12]`。（旧名 `target_code` 仍兼容，建议用 `target_code_list`。） |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.9 创建资源实例（`opsany_cmdb_create_resource`）
**接口名称**：`opsany_cmdb_create_resource`
**功能描述**：在资源仓库中新建一条数据。必须先获取模型字段后整理数据，普通字段数据写入 `data`。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | - | 资源类型（必填）。 |
| **import_type** | String | 否 | - | 导入来源。 |
| **parent_inst** | String | 否 | - | 从属关系资源 ID；置空传 `set_null`。 |
| **data** | Object | **是** | - | 数据对象。Key 为字段标识（code），Value 为具体数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.10 更新资源实例（`opsany_cmdb_update_resource`）
**接口名称**：`opsany_cmdb_update_resource`
**功能描述**：更新资源仓库中的现有数据。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | - | 资源类型（必填）。 |
| **code** | Integer | **是** | - | 资源 ID。 |
| **parent_inst** | String | 否 | - | 从属关系资源 ID（不在 data 内写）。 |
| **data** | Object | **是** | - | 数据对象。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.11 删除资源实例（`opsany_cmdb_delete_resource`）
**接口名称**：`opsany_cmdb_delete_resource`
**功能描述**：从资源仓库中删除指定数据。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | - | 资源类型（必填）。 |
| **code** | Integer | **是** | - | 资源 ID。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

#### 1.12 获取资源模型分组（`opsany_cmdb_get_model_group`）
**接口名称**：`opsany_cmdb_get_model_group`
**功能描述**：获取资源模型分组，用于创建模型时选择分组。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_type** | String | 否 | - | 资源分组类型：`zc`(资产) `yw`(业务) `zz`(组织)。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.13 获取资源模型列表（`opsany_cmdb_get_model`）
**接口名称**：`opsany_cmdb_get_model`
**功能描述**：获取资源模型列表，获取到模型 code 后可以进行模型字段管理。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **model_type** | String | 否 | - | 资源分组类型：`zc`(资产) `yw`(业务) `zz`(组织)。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.14 创建资源模型（`opsany_cmdb_create_model`）
**接口名称**：`opsany_cmdb_create_model`
**功能描述**：创建资源模型，创建后需要创建属性（字段）才可以在资源仓库创建该模型数据。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 模型 code（模型唯一标识，建议全大写，下划线间隔，如 `CLOUD_SERVER`）。 |
| **name** | String | **是** | - | 模型名称。 |
| **model_type** | String | **是** | - | 资源分组类型：`zc`(资产) `yw`(业务) `zz`(组织)。 |
| **model_group** | String | **是** | - | 模型分组 code（通过 `opsany_cmdb_get_model_group` 获取）。 |
| **clone_model** | String | 否 | - | 克隆该模型字段信息，传入要克隆的模型 code。 |
| **built_in** | Boolean | 否 | `false` | 是否为内置模型。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.15 修改资源模型（`opsany_cmdb_update_model`）
**接口名称**：`opsany_cmdb_update_model`
**功能描述**：修改资源模型，支持修改名称、分组和是否内置。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 模型 code（模型唯一标识）。 |
| **name** | String | 否 | - | 模型名称。 |
| **model_group** | String | 否 | - | 模型分组 code（通过 `opsany_cmdb_get_model_group` 获取）。 |
| **built_in** | Boolean | 否 | `false` | 是否为内置模型。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.16 删除资源模型（`opsany_cmdb_delete_model`）
**接口名称**：`opsany_cmdb_delete_model`
**功能描述**：删除资源模型，谨慎删除，当模型没有数据才可以删除。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 模型 code（模型唯一标识）。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.17 创建资源模型字段（`opsany_cmdb_create_model_fields`）
**接口名称**：`opsany_cmdb_create_model_fields`
**功能描述**：创建资源模型属性（字段），仅支持创建普通字段（`is_relationship_field=''`），不支持创建关联关系字段。字段类型及配置请参考「字段类型与后端请求字段说明」附录。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 字段 code，格式：`{model_code}_{code}`。 |
| **name** | String | **是** | - | 字段名称。 |
| **type_name** | String | **是** | - | 字段类型 code（如 `str`、`int`、`float`、`date` 等）。 |
| **model_code** | String | **是** | - | 模型 code（通过 `opsany_cmdb_get_model` 获取）。 |
| **field_group_code** | String | **是** | - | 字段分组 code（通过 `opsany_cmdb_get_resource_fields` 获取）。 |
| **attribute** | Object | **是** | - | 属性配置（默认值、提示、校验规则、下拉选项等），不同字段类型格式不同，详见附录 100.1 字段说明。 |
| **not_null** | Boolean | 否 | `false` | 是否必填。 |
| **built_in** | Boolean | 否 | `false` | 是否为内置属性。 |
| **index** | Number | 否 | - | 排序索引。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.18 修改资源模型字段（`opsany_cmdb_update_model_field`）
**接口名称**：`opsany_cmdb_update_model_field`
**功能描述**：修改资源模型属性（字段），支持修改名称、分组和是否内置。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 字段 code。 |
| **name** | String | **是** | - | 字段名称。 |
| **type_name** | String | **是** | - | 字段类型 code。 |
| **model_code** | String | **是** | - | 模型 code。 |
| **attribute** | Object | **是** | - | 属性配置，固定格式（提示、默认值、校验规则、下拉框数据等）详见附录 100.1 字段说明。 |
| **field_group_code** | String | 否 | - | 字段分组 code。 |
| **not_null** | Boolean | 否 | - | 是否必填。 |
| **built_in** | Boolean | 否 | - | 是否为内置属性。 |
| **index** | Number | 否 | - | 排序索引。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 1.19 删除资源模型字段（`opsany_cmdb_delete_model_field`）
**接口名称**：`opsany_cmdb_delete_model_field`
**功能描述**：删除资源模型字段，谨慎删除，删除后该模型当前字段数据也会被清空。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **code** | String | **是** | - | 字段 code。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

---

#### 1.20 获取资源授权策略（`opsany_cmdb_resource_auth_get`）
**接口名称**：`opsany_cmdb_resource_auth_get`
**功能描述**：获取资源授权策略，用于给普通用户授权各个模型资源（如物理机、云主机、应用），支持按字段条件匹配。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **unique** | String | 否 | - | 授权唯一标识，传入则获取单条授权详情。 |
| **bind_user** | String | 否 | - | 是否带上已授权的用户/用户组信息（获取单条授权时使用）。 |
| **current** | Integer | 否 | `1` | 页码。 |
| **pageSize** | Integer | 否 | `20` | 每页条数。 |
| **search_type** | String | 否 | - | 搜索字段。 |
| **search_data** | String | 否 | - | 搜索数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.21 创建资源授权策略（`opsany_cmdb_resource_auth_create`）
**接口名称**：`opsany_cmdb_resource_auth_create`
**功能描述**：创建资源授权策略，给普通用户授权各个模型资源（如物理机、云主机、应用），支持按字段条件匹配。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **name** | String | **是** | - | 资源授权名称。 |
| **describe** | String | 否 | `""` | 资源授权描述。 |
| **models** | Array[Object] | **是** | - | 模型资源授权详情列表，每个元素对应一个模型的授权规则，结构见下。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

**`models` 对象结构：**

| 字段名 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| **model_code** | String | **是** | 模型代码，例如 `APPLICATION`、`PHYSICAL_MACHINE` 等。 |
| **model_operation_auth** | Object | 否 | 模型操作权限，通常为空对象 `{}`。 |
| **instance_auth** | Object | **是** | 实例授权规则，包含 `auth_type`、`operations`、`auth_rule_groups`。 |

**`instance_auth` 对象结构：**

| 字段名 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| **auth_type** | String | **是** | 授权类型：`"1"` 全部、`"2"` 自定义。 |
| **operations** | Array[String] | **是** | 允许的操作列表：`read`、`create`、`update`、`delete`、`relationship`、`operation`。 |
| **auth_rule_groups** | Array[Object] | 条件必填 | 规则组列表，`auth_type="1"` 时可为空。 |

**`auth_rule_groups` 对象结构：**

| 字段名 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| **group_relationship** | String | **是** | 组内字段条件关系：`"1"` = AND、`"2"` = OR。 |
| **field_relationship** | String | **是** | 字段关系，通常与 `group_relationship` 相同。 |
| **rules** | Array[Object] | **是** | 字段条件列表，每项含 `field_code`、`condition`、`value`。 |

**`rules` 对象结构：**

| 字段名 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| **field_code** | String | **是** | 字段名称。 |
| **condition** | String | **是** | 比较条件：`"1"` 等于、`"2"` 不等于、`"3"` 存在、`"4"` 不存在。 |
| **value** | String | **是** | 条件匹配的值。 |

> 当字段类型为从属关系（`is_relationship_field=1`）或连接关系（`is_relationship_field=2`）时，`value` 需填对应实例的资源 ID（code），需先查询到关联实例再取其 ID。

**JSON 示例：**

```json
{
  "name": "资源授权案例",
  "describe": "",
  "models": [
    {
      "model_code": "APPLICATION",
      "model_operation_auth": {},
      "instance_auth": {
        "auth_type": "2",
        "operations": ["read", "create", "update", "delete"],
        "auth_rule_groups": [
          {
            "group_relationship": "2",
            "field_relationship": "2",
            "rules": [
              {"field_code": "APPLICATION_name", "condition": "1", "value": "opsany"},
              {"field_code": "APPLICATION_IN_BUSINESS", "condition": "1", "value": "1"}
            ]
          }
        ]
      }
    }
  ]
}
```

---

#### 1.22 更新资源授权策略（`opsany_cmdb_resource_auth_update`）
**接口名称**：`opsany_cmdb_resource_auth_update`
**功能描述**：更新资源授权策略，按字段条件匹配各类模型资源。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **unique** | String | **是** | - | 授权唯一标识（修改单条授权）。 |
| **name** | String | **是** | - | 资源授权名称。 |
| **describe** | String | **是** | `""` | 资源授权描述。 |
| **models** | Array[Object] | **是** | - | 模型资源授权详情列表，结构同创建接口的 `models`。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.23 删除资源授权策略（`opsany_cmdb_resource_auth_delete`）
**接口名称**：`opsany_cmdb_resource_auth_delete`
**功能描述**：删除资源授权策略。**仅支持管理员操作**，属破坏性操作，执行前需确认。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **unique** | String | **是** | - | 授权唯一标识（删除单条授权）。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.24 资源授权策略绑定用户（`opsany_cmdb_resource_auth_bind_user`）
**接口名称**：`opsany_cmdb_resource_auth_bind_user`
**功能描述**：将资源授权策略绑定到普通用户或用户组。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **unique** | String | **是** | - | 授权唯一标识。 |
| **user_list** | Array[String] | 否 | - | 用户列表，如 `["demo", "test01"]`。 |
| **group_list** | Array[String] | 否 | - | 用户组 ID 列表，如 `["1", "2"]`。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.25 获取用户或用户组绑定的权限策略（`opsany_cmdb_resource_auth_user_bind_get`）
**接口名称**：`opsany_cmdb_resource_auth_user_bind_get`
**功能描述**：获取指定用户或用户组下已绑定的权限策略。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **username** | String | 否 | - | 用户名。 |
| **rbac_group_id** | String | 否 | - | 用户组 ID。 |
| **current** | Integer | 否 | `1` | 页码。 |
| **pageSize** | Integer | 否 | `20` | 每页条数。 |
| **search_type** | String | 否 | - | 搜索字段。 |
| **search_data** | String | 否 | - | 搜索数据。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.26 普通用户绑定资源授权策略（`opsany_cmdb_resource_auth_user_bind`）
**接口名称**：`opsany_cmdb_resource_auth_user_bind`
**功能描述**：为普通用户（或用户组）绑定资源授权策略。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **username** | String | 否 | - | 用户名。 |
| **rbac_group_id** | String | 否 | - | 用户组 ID。 |
| **auth_list** | Array | **是** | - | 授权策略列表（策略 `unique` 列表）。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

#### 1.27 普通用户解绑资源授权策略（`opsany_cmdb_resource_auth_user_unbind`）
**接口名称**：`opsany_cmdb_resource_auth_user_unbind`
**功能描述**：为普通用户（或用户组）解绑资源授权策略。**仅支持管理员操作**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **username** | String | 否 | - | 用户名。 |
| **rbac_group_id** | String | 否 | - | 用户组 ID。 |
| **auth_list** | Array | **是** | - | 授权策略列表（策略 `unique` 列表）。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

### 2. RBAC（统一权限）接口

#### 2.1 获取全部用户信息（`opsany_rbac_get_or_search_all_user`）
**接口名称**：`opsany_rbac_get_or_search_all_user`
**功能描述**：获取平台全部用户信息（仅管理员）。支持精准查找、模糊搜索及扩展字段（部门、认证来源等）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **username** | String | 否 | - | 用户名精准查找。 |
| **chname** | String | 否 | - | 中文名精准查找。 |
| **search_username** | String | 否 | - | 用户名模糊搜索。 |
| **search_chname** | String | 否 | - | 中文名称模糊搜索。 |
| **search_username_or_chname** | String | 否 | - | 中文名或用户名联合模糊搜索。 |
| **extend** | String | 否 | `all` | 扩展字段，包括部门用户认证来源等全部字段。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |
| **limit** | Integer | 否 | `100` | 返回用户数量上限，默认 100（全平台用户较多建议分页/限制）。 |

#### 2.2 获取当前用户信息（`opsany_rbac_get_my_user_info`）
**接口名称**：`opsany_rbac_get_my_user_info`
**功能描述**：获取当前登录用户（自己）的详细信息。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **extend** | String | 否 | - | 扩展字段，包括部门用户认证来源等全部字段，使用 `"all"`。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 2.3 创建用户（`opsany_rbac_create_user`）
**接口名称**：`opsany_rbac_create_user`
**功能描述**：批量创建用户（仅管理员）。仅支持创建普通用户。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **user_info_list** | Array | **是** | - | 用户信息列表（数组）。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

**`user_info_list` 元素结构（Object）：**

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `username` | String | **是** | 用户名。 |
| `chname` | String | **是** | 中文名。 |
| `password` | String | **是** | 密码（8-20 位，大小写字母+数字）。 |
| `phone` | String | 否 | 手机号。 |
| `email` | String | 否 | 邮箱。 |
| `position` | String | 否 | 职位。 |
| `description` | String | 否 | 描述。 |

#### 2.4 更新用户信息（`opsany_rbac_update_user`）
**接口名称**：`opsany_rbac_update_user`
**功能描述**：批量修改用户信息（仅管理员）。目前仅支持修改启用/禁用状态。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **user_info_list** | Array | **是** | - | 用户信息列表。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

**`user_info_list` 元素结构（Object）：**

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `username` | String | **是** | 用户名。 |
| `is_activate` | Boolean | **是** | 启用禁用状态。 |

#### 2.5 删除用户（`opsany_rbac_delete_user`）
**接口名称**：`opsany_rbac_delete_user`
**功能描述**：批量删除用户（仅管理员）。仅支持删除普通用户或被禁用的用户。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **user_info_list** | Array | **是** | - | 用户名列表（Array）。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间（秒）。 |

---

### 3. Monitor（基础监控）接口

#### 3.1 获取实例告警信息（`opsany_monitor_alert_info`）
**接口名称**：`opsany_monitor_alert_info`
**功能描述**：获取基础监控平台的实例告警信息（需管控平台纳管）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **page** | Integer | 否 | `1` | 页码，打开第几页。 |
| **page_size** | Integer | 否 | `50` | 每页条数。 |
| **pageSize** | Integer | 否 | - | 同 `page_size` 的兼容写法，二者取其一即可。 |
| **host_name** | String | 否 | - | 主机唯一标识/实例名称模糊搜索。 |
| **name** | String | 否 | - | 告警名称模糊搜索。 |
| **severity** | String | 否 | - | 告警级别：`0`(未分类) `1`(信息) `2`(警告) `3`(一般严重) `4`(严重) `5`(灾难)。 |
| **tool_timeout** | Integer | 否 | `120` | 工具请求超时时间（秒）。该接口聚合全部告警，后端较慢（实测 2~30s 波动），调小容易超时失败。 |

**注意**：该接口偶发返回
`Component request third-party system [control] interface [problem_info] error: response time exceeds 30 seconds`，
这是 **ESB 组件访问管控平台的 30 秒硬限制**，不是 MCP 侧超时，调大 `tool_timeout` 无法绕过。
遇到时可稍后重试，或先在平台侧排查管控平台告警积压情况。

---

### 4. 应用监控（Prometheus）接口

#### 4.1 获取应用监控告警（`opsany_prom_alert_info`）
**接口名称**：`opsany_prom_alert_info`
**功能描述**：获取应用监控平台的实例告警，包括管控平台纳管并使用 Prometheus 后在组件监控接入的实例告警和服务拨测告警。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **alert_type** | String | 否 | - | 告警类型：`node`(主机/组件告警)、`blackbox`(服务拨测告警)、`all`(全部告警)。 |
| **severity** | String | 否 | - | 告警级别：`NotClassified`(未分类)、`Information`(信息)、`Warning`(警告)、`Average`(一般严重)、`High`(严重)、`Disaster`(灾难)。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间，告警过多建议增加。 |

---

### 5. 事件中心（Event）接口

#### 5.1 获取事件中心告警（`opsany_event_alert_info`）
**接口名称**：`opsany_event_alert_info`
**功能描述**：获取事件中心我的告警和全部告警，可获取待处理、处理中、已关闭告警。包括管控平台 Prometheus（应用监控）、Zabbix（基础监控）纳管和监控的实例以及第三方接入的告警。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **alert_type** | String | 否 | `my_alert` | 告警范围：`my_alert`(分派给我的告警)、`all_alert`(全部告警)。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间，告警过多建议增加。 |
| **status** | String | 否 | `1` | 告警状态：1 待处理（默认）, 2 处理中, 3 已关闭。 |
| **alert_source** | String | 否 | - | 告警来源：Prometheus, Zabbix, alert_service（第三方接入）。 |
| **trigger_severity** | String | 否 | - | 告警级别：0 未分类, 1 信息, 2 警告, 3 一般严重, 4 严重, 5 灾难。 |
| **code** | Integer | 否 | - | 告警code，来自返回结果 data.code。 |
| **event_id** | String | 否 | - | 告警ID，精确查询某条告警。 |
| **alert_subject** | String | 否 | - | 告警标题，模糊筛选。 |
| **alert_message** | String | 否 | - | 告警内容，模糊筛选。 |
| **hostname** | String | 否 | - | 告警唯一标识（主机/组件/服务拨测的唯一标识），来自返回结果 data.hostname。 |
| **show_name** | String | 否 | - | 实例名称/可见名，来自返回结果 data.show_name。 |
| **host_ip** | String | 否 | - | 实例IP。 |
| **start** | String | 否 | - | 告警开始时间，如 2026-09-01 00:00:00。 |
| **end** | String | 否 | - | 告警结束时间，如 2026-09-19 23:59:59。 |
| **search_type** | String | 否 | - | 通用筛选字段。 |
| **search_data** | String | 否 | - | 通用筛选数据，与 search_type 同时使用。 |
| **current** | Integer | 否 | `1` | 当前页码，默认 1。 |
| **pageSize** | Integer | 否 | `10` | 每页条数，默认 10。 |

---

### 6. Workbench（工作台/ITSM）接口

#### 6.1 获取工单列表（`opsany_workbench_work_order_inst`）
**接口名称**：`opsany_workbench_work_order_inst`
**功能描述**：获取全部工单、待办、已办或我提交的工单。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **current** | String | 否 | - | 页码。 |
| **pageSize** | String | 否 | - | 每页条数。 |
| **data** | String | 否 | - | 分类：`all`(全部) `will`(待办) `already`(已办) `self`(我提交的)。 |
| **order_by** | String | 否 | - | 排序字段。 |
| **status** | String | 否 | - | 工单状态：`0`(进行中) `1`(已结束)。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |
| **data_type** | String | 否 | `page` | 是否分页，默认 page（分页返回）。 |
| **order_type** | String | 否 | - | 工单类型筛选 |
| **create_min_time** | String | 否 | - | 提单时间下限，如 2026-09-01 00:00:00 |
| **create_max_time** | String | 否 | - | 提单时间上限，如 2026-09-19 23:59:59 |
| **number** | String | 否 | - | 工单编号，精确筛选 |
| **title** | String | 否 | - | 工单标题，模糊筛选 |
| **score** | String | 否 | - | 工单评价打分筛选 |
| **contents** | String | 否 | - | 工单评价内容筛选 |
| **follow** | String | 否 | - | 是否只取我跟踪的工单 |
| **search_type** | String | 否 | - | 通用搜索字段 |
| **search_data** | String | 否 | - | 通用搜索数据，与 search_type 同时使用 |

#### 6.2 获取服务分类（`opsany_workbench_work_order_folder`）
**接口名称**：`opsany_workbench_work_order_folder`
**功能描述**：获取全部服务分类，用于搜索指定分类下的工单。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |


#### 6.3 获取服务目录/模板（`opsany_workbench_work_order_temp`）
**接口名称**：`opsany_workbench_work_order_temp`
**功能描述**：获取全部服务目录及表单字段，用于提单前获取字段详情。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | 否 | - | 服务 ID，获取单条详情。 |
| **form_fields** | Boolean | 否 | - | 是否包含表单字段（提单必选）。 |
| **current** | Integer | 否 | - | 页码。 |
| **pageSize** | Integer | 否 | - | 每页条数。 |
| **folder_id** | String | 否 | - | 服务分类 ID（`all` 或具体 ID）。 |
| **data_type** | String | 否 | - | 服务类型：`all`, `tags`, `request`, `change` 等。 |
| **name_or_describe** | String | 否 | - | 名称或描述模糊搜索。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 6.4 提交工单（`opsany_workbench_work_order_submit`）
**接口名称**：`opsany_workbench_work_order_submit`
**功能描述**：根据服务 ID 和表单字段提交新工单。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **submit_from** | String | **是** | - | 提交来源。 |
| **work_order_id** | Integer | **是** | - | 服务 ID。 |
| **follow** | Boolean | 否 | - | 是否跟踪（状态变更通知）。 |
| **field_dict** | Object | **是** | - | 表单内容。Key 为字段 ID，Value 为数据。下拉/级联等需传入 `{"key": "value"}` 格式。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

---

### 7. Job（作业平台）接口

#### 7.1 获取工具市场列表（`opsany_job_get_tool_market_list`）
**接口名称**：`opsany_job_get_tool_market_list`
**功能描述**：获取作业平台工具市场（作业列表和脚本列表）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **data_type** | String | 否 | - | 类型：`job`(作业) `script`(脚本) `all`(全部)。 |
| **script_name** | String | 否 | - | 脚本或作业名称模糊搜索。 |
| **create_user** | String | 否 | - | 创建人模糊搜索。 |
| **job_id** | Integer | 否 | - | 查询特定作业详情。 |
| **script_id** | Integer | 否 | - | 查询特定脚本详情。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |
| **visible** | String | 否 | - | 可见范围筛选：1 私有, 2 公开。 |
| **script_type** | String | 否 | - | 脚本类型筛选：sh / py / ps1 / bat。 |
| **search_type** | String | 否 | - | 通用搜索字段 |
| **search_data** | String | 否 | - | 通用搜索数据，与 search_type 同时使用 |

#### 7.2 获取作业列表（`opsany_job_get_job_list`）
**接口名称**：`opsany_job_get_job_list`
**功能描述**：获取仅需作业 ID 即可执行的作业列表。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **name** | String | 否 | - | 作业名称模糊搜索。 |
| **create_user** | String | 否 | - | 创建人模糊搜索。 |
| **job_id** | Integer | 否 | - | 查询特定作业详情。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |
| **visible** | String | 否 | - | 可见范围筛选：1 私有, 2 公开。 |

#### 7.3 获取脚本列表（`opsany_job_get_script_list`）
**接口名称**：`opsany_job_get_script_list`
**功能描述**：获取脚本列表（执行需脚本 ID 及主机等参数）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **script_name** | String | 否 | - | 脚本名称模糊搜索。 |
| **create_user** | String | 否 | - | 创建人模糊搜索。 |
| **script_id** | Integer | 否 | - | 查询特定脚本详情。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |
| **visible** | String | 否 | - | 可见范围筛选：1 私有, 2 公开。 |
| **script_type** | String | 否 | - | 脚本类型筛选：sh / py / ps1 / bat。 |
| **search_type** | String | 否 | - | 通用搜索字段 |
| **search_data** | String | 否 | - | 通用搜索数据，与 search_type 同时使用 |

#### 7.4 根据 ID 执行作业（`opsany_job_run_job_by_id`）
**接口名称**：`opsany_job_run_job_by_id`
**功能描述**：根据作业 ID 执行作业，返回任务 ID。可根据返回的 `flag` 字段判断是否执行完成（`True`: 完成，`False`: 未完成）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **job_id** | Integer | **是** | - | 作业 ID。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 7.5 根据 ID 执行脚本（`opsany_job_run_script_by_id`）
**接口名称**：`opsany_job_run_script_by_id`
**功能描述**：根据脚本 ID 在指定主机上执行脚本。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **script_id** | Integer | **是** | - | 脚本 ID。 |
| **server** | String | **是** | - | 主机唯一标识（多台用逗号隔开）。 |
| **parameter** | String | 否 | `""` | 脚本参数。 |
| **run_describe** | String | 否 | - | 执行原因。 |
| **time_out** | Integer | 否 | `120` | 脚本执行超时时间（秒）。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 7.6 根据脚本内容执行脚本（`opsany_job_run_script_by_script`）
**接口名称**：`opsany_job_run_script_by_script`
**功能描述**：直接输入脚本内容和主机信息执行脚本，返回任务 ID，可根据任务 ID 获取执行结果。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **server** | String | **是** | - | 主机唯一标识或主机 IP，多台用逗号隔开。主机需为管控平台纳管的主机。 |
| **task_name** | String | 否 | - | 任务名称，简短的任务名称，后续执行任务会根据该名称拼接执行记录。 |
| **server_type** | String | 否 | `host_name` | 主机类型：`host_name`(主机唯一标识)、`ip`(主机IP)。 |
| **script_type** | String | 否 | `sh` | 脚本类型：`sh`(Shell)、`ps1`(PowerShell)、`py`(Python)、`bat`(Bat)。 |
| **script** | String | 否 | - | 脚本内容，直接输入脚本内容。 |
| **parameter** | String | 否 | `""` | 脚本参数。 |
| **run_describe** | String | 否 | - | 执行原因。 |
| **timeout** | Integer | 否 | `120` | 超时时间（秒）。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |


#### 7.7 获取执行结果（`opsany_job_get_run_result_by_log_id`）
**接口名称**：`opsany_job_get_run_result_by_log_id`
**功能描述**：根据任务 ID 获取作业或脚本的执行结果。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **log_id** | Integer | **是** | - | 执行后返回的任务 ID。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |

#### 7.8 创建脚本到脚本仓库（`opsany_job_create_script_library`）
**接口名称**：`opsany_job_create_script_library`
**功能描述**：创建脚本到脚本仓库，仅支持创建私有脚本。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **script_type** | Integer | 否 | - | 脚本类型。 |
| **script_name** | String | **是** | - | 脚本名称。 |
| **version_remarks** | String | 否 | - | 版本备注。 |
| **script** | String | **是** | - | 脚本内容。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间（秒）。 |
| **visible** | String | 否 | `1` | 可见范围：1 私有（默认）, 2 公开。 |

---

### 8. Control（管控平台）接口

#### 8.1 获取纳管主机列表（`opsany_control_get_managed_host_list`）
**接口名称**：`opsany_control_get_managed_host_list`
**功能描述**：获取管控平台纳管的主机列表，数据来自资源平台主机组内三个模型的数据（SERVER, CLOUD_SERVER, VIRTUAL_SERVER）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **host_name_search** | String | 否 | - | 根据主机唯一标识模糊搜索纳管主机。 |
| **show_name_search** | String | 否 | - | 根据主机名称模糊搜索纳管主机。 |
| **ip_search** | String | 否 | - | 根据主机 IP 模糊搜索纳管主机。 |
| **id** | Integer | 否 | - | 根据主机 ID 查询纳管主机，精准查询。 |
| **host_name** | String | 否 | - | 根据主机唯一标识查询纳管主机，精准查询。 |
| **show_name** | String | 否 | - | 根据主机显示名查询纳管主机，精准查询。 |
| **ip** | String | 否 | - | 根据主机 IP 查询纳管主机，精准查询。 |
| **system_type** | String | 否 | - | 根据主机系统类型查询，Linux 或 Windows。 |
| **host_type** | String | 否 | - | 根据主机类型查询，支持 SERVER, CLOUD_SERVER, VIRTUAL_SERVER，多个使用逗号隔开。 |
| **tool_timeout** | Integer | 否 | 30 | 工具请求超时时间。 |
| **group_type** | Integer | 否 | - | 主机分组ID（数字），仅返回该分组下的纳管主机；分组ID取自 opsany_control_get_host_group_list 的 code 字段。 |
| **group_level** | Integer | 否 | - | 获取主机分组的深度（层级），如 2 表示取两层分组。 |

#### 8.2 获取控制器列表（`opsany_control_get_controller_list`）
**接口名称**：`opsany_control_get_controller_list`
**功能描述**：获取管控平台控制器（Proxy）列表，用于纳管主机时指定控制器。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **name** | String | 否 | - | 根据控制器名称搜索。 |
| **id** | Integer | 否 | - | 根据控制器 ID 获取详情。 |
| **tool_timeout** | Integer | 否 | 10 | 工具请求超时时间。 |

#### 8.3 获取主机分组列表（`opsany_control_get_host_group_list`）
**接口名称**：`opsany_control_get_host_group_list`
**功能描述**：获取管控平台主机分组列表，用于纳管主机时添加至该分组（支持嵌套）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **tool_timeout** | Integer | 否 | 10 | 工具请求超时时间。 |
| **name** | String | 否 | - | 根据分组名称搜索，返回该分组及其子分组。 |
| **id** | Integer | 否 | - | 根据分组ID获取分组详情，返回该分组及其子分组。 |

#### 8.4 获取 Zabbix 监控列表（`opsany_control_get_zabbix_list`）
**接口名称**：`opsany_control_get_zabbix_list`
**功能描述**：获取管控平台基础监控插件 ZabbixServer 列表，用于纳管主机时添加基础监控插件。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **tool_timeout** | Integer | 否 | 10 | 工具请求超时时间。 |
| **name** | String | 否 | - | 根据Zabbix实例名称搜索。 |
| **id** | Integer | 否 | - | 根据Zabbix实例ID获取实例详情。 |

#### 8.5 获取 Prometheus 监控列表（`opsany_control_get_prometheus_list`）
**接口名称**：`opsany_control_get_prometheus_list`
**功能描述**：获取管控平台应用监控插件 PrometheusServer 列表，用于纳管主机时添加应用监控插件。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **tool_timeout** | Integer | 否 | 10 | 工具请求超时时间。 |

#### 8.6 获取监控大屏列表（`opsany_control_get_dashboard_list`）
**接口名称**：`opsany_control_get_dashboard_list`
**功能描述**：获取管控平台监控大屏列表，根据标签判断将主机使用该插件监控。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **dashboard_type** | String | 否 | - | 大屏类型，必填：Prometheus 或 Zabbix。 |
| **tool_timeout** | Integer | 否 | 10 | 工具请求超时时间。 |

#### 8.7 获取 Zabbix 模板列表（`opsany_control_get_zabbix_temp_list`）
**接口名称**：`opsany_control_get_zabbix_temp_list`
**功能描述**：获取管控平台 Zabbix 监控模板列表，纳管主机添加 Zabbix 监控插件时使用。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **zabbix_id** | String | **是** | - | 通过 `opsany_control_get_zabbix_list` 获取的 Zabbix 实例 ID。 |
| **tool_timeout** | Integer | 否 | 20 | 工具请求超时时间。 |

#### 8.8 创建纳管主机（`opsany_control_create_host`）
**接口名称**：`opsany_control_create_host`
**功能描述**：添加纳管主机，支持批量纳管，并可配置 Zabbix 或 Prometheus 监控插件。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **host_info_list** | Array | **是** | - | 批量纳管主机列表，主机信息在列表中。 |
| **tool_timeout** | Integer | 否 | 30 | 工具请求超时时间，每增加一台建议延长 2 秒。 |

**`host_info_list` 数组内对象参数详情：**

**基础信息：**

| 字段 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `name` | String | **是** | - | 主机唯一标识。 |
| `show_name` | String | **是** | - | 主机显示名。 |
| `ip` | String | **是** | - | 主机 IP 地址。 |
| `system_type` | String | **是** | - | 操作系统，仅支持 `Linux` 或 `Windows`。 |
| `controller_id` | Integer | **是** | - | 控制器 ID（通过 `opsany_control_get_controller_list` 获取）。 |
| `control_type` | Integer | **是** | - | 管控方式：`1` SSH, `2` Agent, `3` SSH/Agent, `4` Agent/SSH。 |
| `group_id` | Integer | **是** | - | 主机分组 ID（通过 `opsany_control_get_host_group_list` 获取）。 |
| `host_type` | String | **是** | - | 主机类型：`SERVER`(物理机) 或 `VIRTUAL_SERVER`(虚拟机)。 |
| `username` | String | 否 | `root` | 主机系统用户。 |
| `password` | String | 否 | - | 主机密码。 |

**端口配置：**

| 字段 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `ssh_port` | String | 否 | `22` | SSH 端口，Linux 默认 `22`。 |
| `login_port` | String | 否 | `3389` | RDP 端口，Windows 默认 `3389`。 |

**特权提升（Sudo/Su）：**

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `privilege` | Boolean | 否 | 是否开启特权提升。 |
| `privilege_type` | String | 否 | 特权类型：`sudo` 或 `su`。 |
| `privilege_username` | String | 否 | 特权用户名。 |
| `privilege_password` | String | 否 | 特权密码。 |

**监控插件配置：**

| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :--- | :--- |
| `monitor_type` | String | 否 | 监控类型：`Zabbix` 或 `Prometheus`。 |
| `controller_zabbix` | String | 否 | monitor_type 为 Zabbix 时必填。 |
| `controller_prom` | String | 否 | monitor_type 为 Prometheus 时必填。 |
| `bind_port` | Integer | 否 | Prometheus 自定义端口，默认 `9101`。 |
| `template_list` | Array | 否 | Zabbix 模板列表（包含 `temp_name` 和 `temp_id`）。 |
| `dashboard_dict` | Object | 否 | 大屏信息（`uid`, `title`, `url`, `tags`）。 |

**其他配置：**

| 字段 | 类型 | 说明 |
| :--- | :--- | :--- |
| `is_bastion` | Boolean | 是否同步到堡垒机。 |
| `is_bastion_group` | Boolean | 是否同步分组到堡垒机。 |
| `reinstall_zabbix_agent` | Boolean | 是否自动安装 Zabbix 插件。 |
| `reinstall_prom_exporter` | Boolean | 是否自动安装 Prometheus 插件。 |

---

#### 8.9 获取 IP 地址管理分组（`opsany_control_get_ip_manager_group`）
**接口名称**：`opsany_control_get_ip_manager_group`
**功能描述**：获取 IP 地址管理分组，支持树结构、扁平列表和分组详情三种形态。创建或修改子网前需要先获取分组 ID。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | 否 | - | 分组 ID，传入则返回该分组详情。 |
| **flat** | Boolean | 否 | `false` | 是否返回扁平列表。`true` 返回带全路径名称的扁平结构，`false` 或不传返回树结构。 |
| **search_data** | String | 否 | - | 按分组全路径名称模糊筛选，传入时自动按扁平列表返回。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

**返回说明**：

- 传 `flat=false`（默认）：返回原始树结构，保留 `children` 层级关系，不做表头转换。
- 传 `flat=true` 或 `search_data`：返回中文表头表格，含分组全路径名称。

> 建议先传 `flat=true` 获取带全路径名称的扁平列表，便于区分不同层级下的同名分组。

---

#### 8.10 获取子网基础数据（`opsany_control_get_ip_manager_options`）
**接口名称**：`opsany_control_get_ip_manager_options`
**功能描述**：获取创建/修改子网所需的基础数据：子网掩码列表、默认掩码、默认扫描超时时间、分组列表、扫描状态枚举、IP 地址状态枚举、添加方式枚举。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **ip_type** | String | 否 | `C` | 子网掩码类型，**仅支持 `C`**（C 类网段，掩码位 24~31），传 `B` / `all` 等其他值会报错。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

**返回说明**：`subnet_mask_list` 只包含 C 类掩码（`255.255.255.0` ~ `255.255.255.254`），并附带 `default_subnet_mask`（`255.255.255.0`）、`default_timeout`、`group_list`（扁平分组）、`scan_status_list`、`ip_state_list`、`add_type_list`。

> **仅支持 C 类网段**：B 类网段（掩码 16~23）单网段可达 255*255=65534 个地址，扫描耗时长且结果不便于展示，已下线。
> 控制器列表不在本接口返回，请使用 `opsany_control_get_controller_list` 获取。

---

#### 8.11 获取子网列表 / 详情（`opsany_control_get_ip_manager_subnet`）
**接口名称**：`opsany_control_get_ip_manager_subnet`
**功能描述**：获取 IP 地址管理子网列表，或传入 `id` 获取指定子网详情。支持按分组、控制器、扫描状态以及名称/子网地址/描述/VLAN/位置筛选。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | 否 | - | 子网 ID，传入则返回该子网详情。 |
| **ip_manager_group** | Integer | 否 | - | 分组 ID，返回该分组及子分组下的子网（通过 `opsany_control_get_ip_manager_group` 获取）。 |
| **controller** | Integer | 否 | - | 控制器 ID（通过 `opsany_control_get_controller_list` 获取）。 |
| **scan_status** | String | 否 | - | 扫描状态：`not_scan` 未扫描、`scanning` 扫描中、`scanned` 已扫描、`scan_fail` 扫描失败。 |
| **search_type** | String | 否 | `name` | 筛选字段：`name`(子网名称)、`subnet_addr`(子网地址)、`description`(描述)、`vlan_name`(VLAN 名称)、`location`(位置)。 |
| **search_data** | String | 否 | - | 筛选数据，与 `search_type` 配合使用。 |
| **current** | Integer | 否 | `1` | 页码。 |
| **pageSize** | Integer | 否 | `10` | 每页条数，最大 `1000`。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

---

#### 8.12 创建子网（`opsany_control_create_ip_manager_subnet`）
**接口名称**：`opsany_control_create_ip_manager_subnet`
**功能描述**：创建 IP 地址管理子网。子网名称全局唯一，子网地址须为网络地址（主机位为 0）。**子网掩码仅支持 C 类网段（掩码位 24~31）**，B 类掩码（16~23）单网段地址数最多 65534 个，扫描耗时长且不便于展示，已不再支持。掩码列表可通过 `opsany_control_get_ip_manager_options` 获取。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **name** | String | **是** | - | 子网名称，全局唯一。 |
| **subnet_addr** | String | **是** | - | 子网地址，支持 `192.168.1.0`、`192.168.1.0/24`、`"192.168.1.0 255.255.255.0"` 三种写法，须为网络地址。**地址中的掩码位仅支持 C 类（24~31）**，如 `/16` 会被拒绝。 |
| **ip_manager_group** | Integer | **是** | - | 分组 ID（通过 `opsany_control_get_ip_manager_group` 获取）。 |
| **controller** | Integer | **是** | - | 控制器 ID（通过 `opsany_control_get_controller_list` 获取）。 |
| **subnet_mask** | String | 否 | `255.255.255.0` | 子网掩码，**仅支持 C 类网段**（掩码位 24~31，即 `255.255.255.0` ~ `255.255.255.254`），支持 `255.255.255.0` 或 `24` 两种写法。传 B 类掩码会返回错误。 |
| **description** | String | 否 | - | 描述。 |
| **vlan_name** | String | 否 | - | VLAN 名称。 |
| **location** | String | 否 | - | 位置。 |
| **add_type** | String | 否 | `custom` | 添加方式：`custom` 自定义添加、`csv` Excel 导入。 |
| **timeout** | Integer | 否 | `300` | 扫描超时时间（秒），范围 1~86400。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

> MCP 侧会先本地校验掩码，非 C 类掩码直接返回错误、不发起请求；后端（`control/esb_views/ip_manager_views.py` 与 `control/ip_manager/ip_forms.py`）做同样的强校验，因此平台页面创建/修改子网也仅支持 C 类掩码。

---

#### 8.13 修改子网（`opsany_control_update_ip_manager_subnet`）
**接口名称**：`opsany_control_update_ip_manager_subnet`
**功能描述**：修改 IP 地址管理子网。需传入子网 ID 及完整的子网信息。**同样仅支持 C 类网段掩码（掩码位 24~31）**。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | **是** | - | 子网ID，可在工具 opsany_control_get_ip_manager_subnet 中获取。 |
| **name** | String | **是** | - | 子网名称，全局唯一。 |
| **subnet_addr** | String | **是** | - | 子网地址，支持 192.168.1.0 、192.168.1.0/24 、"192.168.1.0 255.255.255.0" 三种写法，须为网络地址（主机位为0）。地址中的掩码位仅支持 C 类（24~31），如 /16 这类 B 类掩码已不支持。 |
| **ip_manager_group** | Integer | **是** | - | 分组ID，可在工具 opsany_control_get_ip_manager_group 中获取。 |
| **controller** | Integer | **是** | - | 控制器ID，可在工具 opsany_control_get_controller_list 中获取。 |
| **subnet_mask** | String | 否 | - | 子网掩码，仅支持 C 类网段（掩码位 24~31，即 255.255.255.0 ~ 255.255.255.254），支持 255.255.255.0 或 24 两种写法，默认 255.255.255.0。B 类掩码（16~23）已不支持。 |
| **description** | String | 否 | - | 描述。 |
| **vlan_name** | String | 否 | - | VLAN名称。 |
| **location** | String | 否 | - | 位置。 |
| **add_type** | String | 否 | - | 添加方式：custom 自定义添加, csv Excel导入，默认 custom。 |
| **timeout** | Integer | 否 | - | 扫描超时时间(秒)，范围 1~86400，默认 300。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间 |

> 说明：ESB 通道对已注册通道仅放行 GET/POST 方法，本工具在调用侧以 POST 方式请求 `put_ip_manager_subnet` 组件，组件内部再以 PUT 请求管控平台后端，对使用者透明。

---

#### 8.14 删除子网（`opsany_control_delete_ip_manager_subnet`）
**接口名称**：`opsany_control_delete_ip_manager_subnet`
**功能描述**：删除 IP 地址管理子网，支持批量删除，子网下的 IP 地址会一并删除（请谨慎操作）。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer / String / Array | **是** | - | 子网 ID，支持单个 ID(`1`)、ID 列表(`[1,2]`)、逗号分隔字符串(`"1,2"`)。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

**返回说明**：返回 `deleted_id_list`（已删除子网 ID 列表）与 `deleted_ip_count`（一并删除的 IP 数量）。

> 说明：同 8.13，调用侧以 POST 方式请求 `delete_ip_manager_subnet` 组件。

---

#### 8.15 发起 / 停止子网扫描（`opsany_control_scan_ip_manager_subnet`）
**接口名称**：`opsany_control_scan_ip_manager_subnet`
**功能描述**：发起子网扫描或停止正在进行的子网扫描。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | **是** | - | 子网 ID（通过 `opsany_control_get_ip_manager_subnet` 获取）。 |
| **scan_type** | String | 否 | `ip` | 扫描类型：`ip` 发起扫描、`ip_stop` 停止扫描。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

> 发起扫描后可用 `opsany_control_get_ip_manager_subnet_scan` 轮询扫描状态和结果统计。大网段扫描耗时较长，需适当加大 `tool_timeout`。

---

#### 8.16 获取子网扫描状态（`opsany_control_get_ip_manager_subnet_scan`）
**接口名称**：`opsany_control_get_ip_manager_subnet_scan`
**功能描述**：获取子网扫描状态与扫描结果统计（IP 总数、已使用、可用、未扫描数量等），可用于轮询扫描任务进度。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | 否 | - | 子网 ID，与 `cache_key` 至少传一个。 |
| **cache_key** | String | 否 | - | 扫描缓存 key（发起扫描接口返回），用于轮询任务状态。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

> `id` 与 `cache_key` 至少传一个；仅传 `cache_key` 时可直接轮询刚刚发起的扫描任务。

---

#### 8.17 获取 IP 地址列表 / 详情（`opsany_control_get_ip_manager_address`）
**接口名称**：`opsany_control_get_ip_manager_address`
**功能描述**：获取指定子网下的 IP 地址列表，或传入 `id` 获取 IP 地址详情。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **id** | Integer | 否 | - | IP 地址 ID，传入则返回该 IP 地址详情。 |
| **ip_manager** | Integer | 否 | - | 子网 ID，查询 IP 地址列表时必传（通过 `opsany_control_get_ip_manager_subnet` 获取）。 |
| **state** | String | 否 | - | IP 状态筛选：`Userd` 已使用、`Avacliable` 可用、`Notcsan` 未扫描。 |
| **ip_address** | String | 否 | - | IP 地址模糊筛选。 |
| **current** | Integer | 否 | `1` | 页码。 |
| **pageSize** | Integer | 否 | `10` | 每页条数，最大 `1000`。 |
| **tool_timeout** | Integer | 否 | `30` | 工具请求超时时间。 |

---

#### 8.18 附：IP 地址管理枚举与调用链路

**枚举值说明：**

| 枚举 | 取值 | 说明 |
| :--- | :--- | :--- |
| **扫描状态** (`scan_status`) | `not_scan` / `scanning` / `scanned` / `scan_fail` | 未扫描 / 扫描中 / 已扫描 / 扫描失败 |
| **IP 状态** (`state`) | `Userd` / `Avacliable` / `Notcsan` | 已使用 / 可用 / 未扫描（注意后端拼写，勿改写） |
| **添加方式** (`add_type`) | `custom` / `csv` | 自定义添加 / Excel 导入 |
| **扫描类型** (`scan_type`) | `ip` / `ip_stop` | 发起扫描 / 停止扫描 |
| **掩码类型** (`ip_type`) | `C` | 仅支持 C 类（掩码位 24~31）；B 类扫描量 255*255 过大，已下线。创建/修改子网的 `subnet_mask` 同样只接受 24~31 |

**典型调用链路：**

```
① 准备阶段
   opsany_control_get_ip_manager_group  (flat=true, 取分组 ID)
   opsany_control_get_controller_list   (取控制器 ID)
   opsany_control_get_ip_manager_options (可选，取掩码与枚举)

② 创建子网
   opsany_control_create_ip_manager_subnet

③ 扫描与查看
   opsany_control_scan_ip_manager_subnet        (scan_type=ip)
   opsany_control_get_ip_manager_subnet_scan    (轮询状态，必要时 scan_type=ip_stop 停止)
   opsany_control_get_ip_manager_address        (查看扫描出的 IP 列表)

④ 修改 / 删除
   opsany_control_update_ip_manager_subnet
   opsany_control_delete_ip_manager_subnet      (子网下 IP 一并删除)
```

---

### 9. KBase（知识库）接口

#### 9.1 获取知识库列表（`opsany_kbase_read_kbase_list`）
**接口名称**：`opsany_kbase_read_kbase_list`
**功能描述**：获取知识库平台全部知识库，知识库内有各类文章和文档。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **data_type** | String | 否 | - | 数据类型：`all`(全部)、`public`(公共)、`involved`(我参与的)、`favorite`(我收藏的)、`owner`(我拥有的)。 |
| **search_type** | String | 否 | - | 搜索字段：`name`(名称)、`description`(描述)。 |
| **search_data** | String | 否 | - | 搜索数据，与 `search_type` 同时使用。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

#### 9.2 获取知识库文章（`opsany_kbase_read_kbase_article`）
**接口名称**：`opsany_kbase_read_kbase_article`
**功能描述**：获取知识库平台某一知识库内的文章和文档，可获取列表和单条数据。
**请求参数**：

| 参数名 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| **unique_code** | String | 否 | - | 文章唯一标识，获取单条文章内容。 |
| **data_type** | String | 否 | - | 数据类型：`all`(全部文章)、`self`(我的文章)、`folder`(按目录筛选)、`favorite`(我收藏的)、`single`(单条)。 |
| **kbase** | String | 否 | - | 知识库唯一标识（通过 `opsany_kbase_read_kbase_list` 获取的 `unique_code` 字段）。 |
| **current** | String | 否 | - | 当前页码。 |
| **pageSize** | String | 否 | - | 每页条数。 |
| **search_type** | String | 否 | - | 搜索字段：`title`(文章标题)。 |
| **search_data** | String | 否 | - | 搜索数据，与 `search_type` 同时使用。 |
| **tool_timeout** | Integer | 否 | `60` | 工具请求超时时间。 |

---

### 100.1 字段说明附录

字段类型与后端请求字段说明。

#### 公共基础字段（所有类型通用）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `name` | `form.name` | string | 字段名称 |
| `code` | `form.code`（新增时拼接：`{model_code}_{code}`） | string | 字段标识 |
| `type_name` | `form.type_name` | string | 字段类型 code |
| `not_null` | `form.not_null` | boolean | 是否必填 |
| `built_in` | `form.built_in` | boolean | 是否内置属性 |
| `model_code` | `this.model_code` | string | 所属模型 code |
| `field_group_code` | `form.field_group_code` | string | 所属字段组 code |
| `index` | `this.fieldLength` | number | 排序索引 |
| `attribute.rule_id` | `form2.rule_id` | string\|number | 校验规则 ID（`"empty"` 表示无校验） |
| `attribute.rule` | `form2.rule` | object | 校验规则 `{ re: "正则表达式" }` |

---

#### str（单行文本）/ textarea（多行文本）/ link（链接）

| 字段 | 来源 | 类型 | 适用类型 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `attribute.默认值` | `form2["默认值"]` | string | str/textarea/link | 默认值 |
| `attribute.maxLen` | `form2.maxLen` | number | str/textarea | 最大长度（link 无此字段） |
| `attribute.用户提示` | `form2["用户提示"]` | string | 全部 | 占位提示文本 |

**JSON 示例（str）：**

```json
{
  "name": "主机名",
  "code": "host_name",
  "type_name": "str",
  "not_null": true,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 0,
  "attribute": {
    "默认值": "",
    "maxLen": 100,
    "用户提示": "请输入主机名",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### int（整数）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.单位` | `form2["单位"]` | string | 单位（如"个"、"台"） |
| `attribute.默认值` | `form2["默认值"]` | number | 默认值 |
| `attribute.minLen` | `form2.minLen` | number | 最小值 |
| `attribute.maxLen` | `form2.maxLen` | number | 最大值 |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "CPU核数",
  "code": "cpu_cores",
  "type_name": "int",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 1,
  "attribute": {
    "单位": "核",
    "默认值": 4,
    "minLen": 1,
    "maxLen": 128,
    "用户提示": "请输入CPU核数",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### float（浮点型）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.rule_id` | `form2.rule_id` | string\|number | 校验规则 ID |

**JSON 示例：**

```json
{
  "name": "内存大小",
  "code": "memory_size",
  "type_name": "float",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 2,
  "attribute": {
    "rule_id": 1,
    "rule": { "re": "[1-9][0-9]*.[0-9]*|0\\.[0-9]*[1-9][0-9]*" }
  }
}
```

---

#### date（日期时间）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.默认值` | `form2["默认值"]` | string | 默认值，格式 `YYYY-MM-DD HH:mm:ss` |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "采购日期",
  "code": "purchase_date",
  "type_name": "date",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 3,
  "attribute": {
    "默认值": "2024-01-01 00:00:00",
    "用户提示": "请选择日期",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### expiredDate（到期时间）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.默认值` | `form2["默认值"]` | string | 默认值，格式 `YYYY-MM-DD HH:mm:ss` |
| `attribute.expire_day` | `form2.expire_day` | number | 到期天数（选择此类型时自动设为 30） |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "维保到期",
  "code": "warranty_expire",
  "type_name": "expiredDate",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 4,
  "attribute": {
    "默认值": "2025-01-01 00:00:00",
    "expire_day": 30,
    "用户提示": "请选择到期时间",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### richText（富文本）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.富文本` | `form2["富文本"]` | string | 富文本 HTML 内容 |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "备注",
  "code": "description",
  "type_name": "richText",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 5,
  "attribute": {
    "富文本": "<p>详细说明</p>",
    "用户提示": "请输入备注",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### dropDown（下拉菜单）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.选项` | `dropDownList` | `[{name, id}]` | 选项列表（`name`=选项名/显示名，`id`=选项值/唯一标识，id 使用变量格式，理论上不可修改） |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "状态",
  "code": "status",
  "type_name": "dropDown",
  "not_null": true,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 6,
  "attribute": {
    "选项": [
      { "name": "运行中", "id": "running" },
      { "name": "已停止", "id": "stop" },
      { "name": "故障", "id": "fault" }
    ],
    "用户提示": "请选择状态",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### 复合数据

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.tableData` | `this.tableData` | `[{name, key, type, uuid}]` | 复合数据结构体子字段列表（`name`=名称, `key`=标识, `type`=类型, `uuid`=唯一标识） |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

注意：`composite_type`（1=手动新建，2=从模型导入）仅用于 UI 交互，不会发送到后端。

**JSON 示例：**

```json
{
  "name": "扩展信息",
  "code": "ext_info",
  "type_name": "复合数据",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 7,
  "attribute": {
    "tableData": [
      { "name": "字段A", "key": "field_a", "type": "str", "uuid": "xxx-xxx" },
      { "name": "字段B", "key": "field_b", "type": "str", "uuid": "yyy-yyy" }
    ],
    "用户提示": "",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### password（密码）

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `attribute.minLen` | `form2.minLen` | number | 最小长度 |
| `attribute.maxLen` | `form2.maxLen` | number | 最大长度 |
| `attribute.用户提示` | `form2["用户提示"]` | string | 占位提示文本 |

**JSON 示例：**

```json
{
  "name": "密码",
  "code": "password",
  "type_name": "password",
  "not_null": true,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 8,
  "attribute": {
    "minLen": 6,
    "maxLen": 32,
    "用户提示": "请输入密码",
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### file（附件）

```json
{
  "name": "附件",
  "code": "attachment",
  "type_name": "file",
  "not_null": false,
  "built_in": false,
  "model_code": "host",
  "field_group_code": "basic",
  "index": 9,
  "attribute": {
    "rule_id": "empty",
    "rule": {}
  }
}
```

---

#### 编辑字段（PUT）额外参数

编辑字段时，在新增参数基础上增加以下顶层字段：

| 字段 | 来源 | 类型 | 说明 |
| :--- | :--- | :--- | :--- |
| `field_name` | `form.name` | string | 字段名称 |
| `field_code` | `form.code` | string | 字段 code |
| `is_relationship_field` | `form2["关系类型"]` | string | 固定为 `"1"` |
| `not_null` | `form.not_null` | boolean | 是否必填 |
| `built_in` | `form.built_in` | boolean | 是否内置 |
| `describe` | `form2["用户提示"]` | string | 描述提示 |

---

#### 附录：校验规则

| 规则名称 | field_type | 正则 |
| :--- | :--- | :--- |
| 正浮点数 | float | `[1-9][0-9]*.[0-9]*\|0\.[0-9]*[1-9][0-9]*` |
| 负浮点数 | float | `-([1-9][0-9]*.[0-9]*\|0\.[0-9]*[1-9][0-9]*)` |
| 仅小写字母 | str | `^[a-z]*$` |
| 仅大写字母 | str | `^[A-Z]*$` |
| 仅包含英文字母和数字 | str | `^[a-zA-Z0-9]*$` |
| 仅包含英文字母和数字、下划线、中划线、英文小数点 | str | `^[\.a-zA-Z0-9_-]*$` |
| 仅包含中文 | str | `^[一-龥]*$` |
| 邮件 | str | `\w[-\w.+]*@([A-Za-z0-9][-A-Za-z0-9]+\.)+[A-Za-z]{2,14}` |
| 手机 | str | `0?(13\|14\|15\|18\|17)[0-9]{9}` |
| 身份证号 | str | `[0-9]{17}[[0-9]\|x]\|[0-9]{15}` |
| QQ 号码 | str | `[1-9]([0-9]{4,10})` |
| IP 地址 | str | `^((25[0-5]\|2[0-4]\d\|[1]{1}\d{1}\d{1}\|[1-9]{1}\d{1}\|\d{1})($\|(?!\.$)\.)){4}$` |
| 正整数 | int | `[1-9][0-9]*` |
| 负整数 | int | `-[1-9][0-9]*` |
| 整数 | int | `-?[1-9][0-9]*` |

---

### 附录：MCP 客户端配置参考

#### 启动 MCP Server

```bash
cd opsany-mcp-server
python server.py --config config/config.yaml
```

#### TRAE IDE 配置

```json
{
    "name": "opsany-mcp-server",
    "url": "http://${DOMAIN_NAME}:8020/sse",
    "headers": {
        "username": "admin",
        "user-api-token": "${USER_ACCESS_TOKEN}",
        "mcp-auth-token": "${MCP_AUTH_TOKEN}"
    }
}
```

- `username`：OpsAny 当前用户名
- `user-api-token`：OpsAny 工作台 → 个人设置 → API Token
- `mcp-auth-token`：config.yaml 中 `auth_token` 值

#### 常见问题排查

**连接失败：** 确认 MCP Server 正在运行，检查 URL 是否正确（应为 `http://host:8020/sse`），查看服务器日志。

**认证失败：** 检查 `config.yaml` 中的 API 凭证，确认 OpsAny 平台地址可访问，验证用户权限是否足够。

**数据返回为空：** 确认 OpsAny 平台中有相关资源数据，检查搜索关键词是否正确，尝试不使用搜索参数获取全部数据。
