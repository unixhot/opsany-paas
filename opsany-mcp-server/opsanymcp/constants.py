# -*- coding: utf-8 -*-
"""
OpsAny MCP Server 公共常量与跨模块约定。

## 工具命名契约（新增/改名工具时必读）

一个 MCP 工具要能真正调通，必须三处命名**逐字一致**：

1. `opsanymcp/api/base_api.py` → `APIEndpoints.opsany_xxx = {系统} + "{ESB组件文件名}/"`
2. `opsanymcp/api/{系统}_api.py` → 同名方法（`BaseObj.run` 用 `getattr(self, self.name)` 分发；
   方法内用 `inspect.currentframe().f_code.co_name` 取函数名再 `getattr(APIEndpoints, fun_name)` 取路径）
3. `tool_list.py` → `TOOL_{系统}_DICT` 里的 `name`

漏任一处都只在运行期暴露，且报错形态不同：
- 漏 1 → "工具 xxx中函数API(APIEndpoints)未定义"
- 漏 2 → "Unknown OpsAny Tool: xxx"
- 漏 3 → 工具不出现在 tools 列表里
静态自检：`python tests/audit_tools.py`（A/B/C/D/E 五项应为 0）
"""

# ESB 组件调用方式限制：数据库已注册的通道只放行 GET / POST
# （esb/channel/base.py → get_channel_by_path 中的 `method in ['GET', 'POST']`），
# 其余方法会 fallback 到 preset_channels 并最终 404。
ESB_ALLOWED_METHODS = ("GET", "POST")

# ESB 参数解析（esb/common/base_utils.get_request_params）：
#   GET      → 只读取 query string，请求 body 被完全忽略
#   其他方法 → 只读取 JSON body，query string 被完全忽略
# 因此参数必须按 method 放在正确的一侧，否则会被静默丢弃。
# BaseObj.call 已按该规则自动归位，业务方法只需正常传参。
ESB_GET_READS = "query"
ESB_OTHER_READS = "json_body"

# ---- IP 地址管理（与 control-backend/control/constants.py 保持一致）----
# 仅支持 C 类网段：B 类网段单网段可达 255*255=65534 个地址，扫描耗时长且不便于展示
IP_MANAGER_SUPPORTED_IP_TYPE = "C"
IP_MANAGER_SUPPORTED_MASK_COUNTS = tuple(range(24, 32))
IP_MANAGER_MASK_DESC = "、".join(str(i) for i in IP_MANAGER_SUPPORTED_MASK_COUNTS)

IP_MANAGER_SUBNET_FIELDS = [
    "name", "subnet_addr", "ip_manager_group", "controller", "subnet_mask",
    "description", "vlan_name", "location", "add_type", "timeout",
]

# 枚举值（与后端一致，用于表头说明）
IP_MANAGER_SCAN_STATUS = "not_scan:未扫描 scanning:扫描中 scanned:已扫描 scan_fail:扫描失败"
IP_MANAGER_IP_STATE = "Userd:已使用 Avacliable:可用 Notcsan:未扫描"

IP_MANAGER_UNSUPPORTED_IP_TYPE_MESSAGE = (
    "参数 ip_type 不合法，仅支持 C（C 类网段）。B 类网段扫描量为 255*255 级别，耗时长且不便于展示，已不再支持"
)
IP_MANAGER_UNSUPPORTED_MASK_MESSAGE = (
    "子网掩码 {mask} 不合法，仅支持 C 类网段（掩码位 {supported}），例如 255.255.255.0 或 24。"
    "B 类网段（掩码位 16~23）单网段地址数最多 65534 个，扫描耗时长且不便于展示，已不再支持"
)
