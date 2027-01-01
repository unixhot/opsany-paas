import inspect
import ipaddress

from opsanymcp.api.base_api import BaseObj
from opsanymcp.constants import (
    IP_MANAGER_SUBNET_FIELDS,
    IP_MANAGER_SCAN_STATUS,
    IP_MANAGER_IP_STATE,
    IP_MANAGER_SUPPORTED_IP_TYPE,
    IP_MANAGER_SUPPORTED_MASK_COUNTS,
    IP_MANAGER_MASK_DESC,
    IP_MANAGER_UNSUPPORTED_IP_TYPE_MESSAGE,
    IP_MANAGER_UNSUPPORTED_MASK_MESSAGE,
)


def _ip_manager_mask_count(subnet_addr, subnet_mask):
    """
    解析本次提交的掩码位：优先取 subnet_mask，其次取 subnet_addr 中的 /xx 或空格分隔的掩码
    解析不出返回 None（最终由后端校验）
    """
    candidates = []
    subnet_mask = str(subnet_mask).strip() if subnet_mask not in [None, ""] else ""
    subnet_addr = str(subnet_addr).strip() if subnet_addr not in [None, ""] else ""
    if subnet_mask:
        candidates.append(subnet_mask)
    if "/" in subnet_addr:
        candidates.append(subnet_addr.split("/", 1)[1])
    elif " " in subnet_addr:
        parts = subnet_addr.split()
        if len(parts) > 1:
            candidates.append(parts[1])
    for item in candidates:
        item = item.strip()
        try:
            mask_count = int(item)
        except ValueError:
            try:
                mask_count = ipaddress.IPv4Network("0.0.0.0/" + item, strict=False).prefixlen
            except Exception:
                continue
        if 0 <= mask_count <= 32:
            return mask_count
    return None


def _ip_manager_unsupported_mask_message(mask_count, subnet_mask=None):
    mask_text = "{} (/{})".format(subnet_mask, mask_count) if subnet_mask else "/{}".format(mask_count)
    return IP_MANAGER_UNSUPPORTED_MASK_MESSAGE.format(mask=mask_text, supported=IP_MANAGER_MASK_DESC)


class ControlApi(BaseObj):
    def opsany_control_get_managed_host_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        host_name_search = kwargs.get('host_name_search')
        show_name_search = kwargs.get('show_name_search')
        ip_search = kwargs.get('ip_search')
        id = kwargs.get('id')
        host_type = kwargs.get('host_type')
        host_name = kwargs.get('host_name')
        show_name = kwargs.get('show_name')
        ip = kwargs.get('ip')
        system_type = kwargs.get("system_type")
        group_type = kwargs.get("group_type")
        group_level = kwargs.get("group_level")
        body = {"token_data": self.api_token}

        if show_name_search: body["show_name"] = show_name_search
        if host_name_search: body["name"] = host_name_search
        if ip_search: body["ip"] = ip_search
        if system_type: body["system_type"] = system_type
        if group_type: body["group_type"] = group_type
        if host_type: body["host_type"] = host_type
        if group_level: body["group_level"] = group_level

        if id:
            body["search_type"] = "search_id_list"
            body["search_data"] = id
        elif host_name:
            body["search_type"] = "search_name_list"
            body["search_data"] = host_name
        elif ip:
            body["search_type"] = "search_ip_list"
            body["search_data"] = ip
        elif show_name:
            body["search_type"] = "search_show_name_list"
            body["search_data"] = show_name
        status, data_list, mess = self.call(fun_name, "POST", {}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "normal": "正常主机数",
            "not_normal": "不正常主机数",
            "agent_info": "主机列表(每项为一个主机对象)",
            "agent_info.id": "主机ID",
            "agent_info.ip": "主机IP",
            "agent_info.host_name": "主机唯一标识",
            "agent_info.show_name": "主机显示名",
            "agent_info.system_name": "系统名称",
            "agent_info.system_type": "系统类型",
            "agent_info.system_details": "系统类型描述",
            "agent_info.ssh_agent_state": "可执行状态",
            "agent_info.ssh_agent_state.id": "可执行状态ID",
            "agent_info.ssh_agent_state.state": "可执行状态",
            "agent_info.agent_state": "Agent状态",
            "agent_info.agent_state.id": "Agent状态ID",
            "agent_info.agent_state.state": "Agent状态",
            "agent_info.ssh_state": "SSH状态",
            "agent_info.ssh_state.id": "SSH状态ID",
            "agent_info.ssh_state.state": "SSH状态",
            "agent_info.control_type": "纳管方式",
            "agent_info.control_type.id": "纳管方式ID",
            "agent_info.control_type.state": "纳管方式",
            "agent_info.group": "主机分组",
            "agent_info.controller_name": "控制名称",
            "agent_info.controller_id": "控制器ID",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_controller_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 10)
        name = kwargs.get('name')
        id = kwargs.get('id')
        params = {}
        if name:
            params["search_type"] = "name"
            params["search_data"] = name
        if id:
            params["search_type"] = "id"
            params["search_data"] = id

        status, data_list, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "ID",
            "name": "控制器名称",
            "type": "控制器类型",
            "state1": "内网控制器状态",
            "state2": "外网控制器状态",
            "proxy_description": "控制器描述",
        }
        if id and data_list:
            headers.update({
                "proxy_url": "内网控制器地址",
                "proxy_public_url": "外网控制器地址",
                "proxy_agent_count": "纳管主机数量",
                "proxy_network_count": "纳管网络设备数量",
                "proxy_prom_count": "纳管Prometheus实例数量",
                "proxy_ip_count": "纳管IP地址数量",
                "proxy_database_count": "纳管数据库数量",
                "proxy_web_count": "纳管Web服务数量",
                "proxy_middleware_count": "纳管中间件数量",
            })


        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_host_group_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 60)
        name = kwargs.get('name')
        id = kwargs.get('id')
        params = {}
        if name:
            params["search_type"] = "name"
            params["search_data"] = name
        if id:
            params["search_type"] = "id"
            params["search_data"] = id
        status, data_list, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "code": "分组ID",
            "name": "分组名称",
            "auth": "当前用户是否有权限(True:有权限 False:无权限)",
            "self_count": "当前组内主机实例数量",
            "count": "主机实例数量(含子分组)",
            "children": "子分组",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_zabbix_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 10)
        name = kwargs.get('name')
        id = kwargs.get('id')
        params = {}
        if name:
            params["search_type"] = "name"
            params["search_data"] = name
        if id:
            params["search_type"] = "id"
            params["search_data"] = id
        status, data_list, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "ID",
            "name": "实例名称",
            "group_name": "Zabbix组名",
            "description": "描述",
            "default": "是否默认",
            "version": "Zabbix版本",
            "zabbix_state": "状态",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_prometheus_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 10)
        body = {"output": "all"}
        status, data_list, mess = self.call(fun_name, "POST", {}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "实例组ID",
            "name": "实例组名称",
            "description": "实例组描述",
            "prom_list": "Prometheus实例列表",
            "prom_list.id": "Prometheus实例ID",
            "prom_list.name": "Prometheus实例名称",
            "prom_list.built_in": "是否内置",
            "prom_list.description": "Prometheus实例描述",
            "prom_list.default": "是否默认实例",
            "prom_list.prom_state": "Prometheus状态",
            "prom_list.consul_state": "Consul状态",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_dashboard_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 10)
        dashboard_type = kwargs.get("dashboard_type")
        # 该组件由 ESB 以 POST 方式路由，ESB 对 POST 只读取 JSON body（忽略 query），
        # 参数放 params 会被静默丢弃，因此统一走 body。
        body = {}
        if dashboard_type:
            body["dashboard_type"] = dashboard_type
        status, data_list, mess = self.call(fun_name, "POST", {}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "folder_title": "大屏分组名称",
            "dashboard_list": "大屏列表",
            "dashboard_list.uid": "大屏UID",
            "dashboard_list.title": "大屏名称",
            "dashboard_list.url": "大屏访问地址",
            "dashboard_list.tags": "大屏标签",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_get_zabbix_temp_list(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 20)
        zabbix_id = kwargs.get("zabbix_id")
        params_data = {}
        if zabbix_id:
            params_data["zabbix_id"] = zabbix_id
        status, data_list, mess = self.call(fun_name, "GET", params_data, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "templateid": "模板ID",
            "name": "模板名称",
            "items": "监控项数量",
            "triggers": "触发器数量",
            "graphs": "图表数量",
            "templategroups": "模板分组([{groupid, name}])",
            "templates": "继承模板数量",
            "hosts": "关联主机数量",
            "tags": "标签([{tag, value}])",
        }

        return self._rows_to_result(data_list, headers, mess)

    def opsany_control_create_host(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        body = kwargs
        status, user_list, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)

        result_headers = {
            "success_dict": "创建成功信息",
            "error_dict": "创建失败信息",
        }
        return self._rows_to_result(user_list, result_headers, mess)

    # ------------------------------------------------------------------ #
    # IP地址管理（IP Manager）
    # 对应 ESB 组件：get_ip_manager_group / get_ip_manager_options /
    #   ip_manager_subnet（get/post/put/delete）/ ip_manager_subnet_scan（get/post）/
    #   get_ip_manager_address
    # 行 -> 表头 的转换统一走 BaseObj._rows_to_result / flatten_row，此处不再重复实现
    # ------------------------------------------------------------------ #

    def opsany_control_get_ip_manager_group(self, **kwargs):
        """IP地址管理 - 获取IP地址管理分组（树结构 / 扁平列表 / 分组详情）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        params = {}
        for key in ["id", "flat", "search_data"]:
            if kwargs.get(key) not in [None, ""]:
                params[key] = kwargs.get(key)

        status, data, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)

        # 树结构带 children 字段，转表头会丢失层级关系，直接返回原始结构
        if isinstance(data, list) and any(
                isinstance(i, dict) and "children" in i for i in data):
            return self.to_json(True, mess, data)

        headers = {
            "id": "分组ID(创建子网时使用)",
            "name": "分组名称",
            "parent_id": "父分组ID(顶层为null)",
            "full_name": "分组全路径名称",
            "level": "分组层级(0为顶层)",
            "count": "分组内子网数量",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_get_ip_manager_options(self, **kwargs):
        """IP地址管理 - 获取创建/修改子网所需的基础数据（仅 C 类网段的掩码、分组、枚举）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        # 仅支持 C 类网段：B 类网段扫描量为 255*255 级别，耗时长且不便于展示
        ip_type = str(kwargs.get("ip_type") or "").strip().upper() or IP_MANAGER_SUPPORTED_IP_TYPE
        if ip_type != IP_MANAGER_SUPPORTED_IP_TYPE:
            return self.to_json(False, IP_MANAGER_UNSUPPORTED_IP_TYPE_MESSAGE)
        params = {"ip_type": ip_type}

        status, data, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        # 返回的是掩码列表/分组列表/多组枚举的嵌套配置数据，保留原始结构更实用
        if not data:
            return self.to_json(False, "获取当前资源数据为空", data)
        return self.to_json(True, mess, data)

    def opsany_control_get_ip_manager_subnet(self, **kwargs):
        """IP地址管理 - 获取子网列表 / 子网详情（传 id）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        keys = ["id", "ip_manager_group", "controller", "scan_status",
                "search_type", "search_data", "current", "pageSize"]
        params = {k: kwargs.get(k) for k in keys if kwargs.get(k) not in [None, ""]}

        status, data, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "子网ID",
            "name": "子网名称",
            "subnet_addr": "子网地址",
            "subnet_mask": "子网掩码",
            "description": "描述",
            "vlan_name": "VLAN名称",
            "location": "位置",
            "ip_manager.id": "所属分组ID",
            "ip_manager.name": "所属分组名称",
            "controller.id": "控制器ID",
            "controller.name": "控制器名称",
            "scan_status": "扫描状态({})".format(IP_MANAGER_SCAN_STATUS),
            "scan_message": "扫描信息",
            "last_scan_time": "最后扫描时间",
            "add_type": "添加方式(custom:自定义添加 csv:Excel导入)",
            "timeout": "扫描超时时间(秒)",
            "ip_total_count": "IP总数",
            "ip_used_count": "已使用数量",
            "ip_available_count": "可用数量",
            "ip_transient_count": "瞬态数量",
            "ip_not_scanned_count": "未扫描数量",
            "usage_rate": "使用率(%)",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_create_ip_manager_subnet(self, **kwargs):
        """IP地址管理 - 创建子网（仅支持 C 类网段掩码：/24 ~ /31）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)

        # 仅支持 C 类网段掩码，前置校验避免发起必然失败的请求（后端同样会校验）
        mask_count = _ip_manager_mask_count(kwargs.get("subnet_addr"), kwargs.get("subnet_mask"))
        if mask_count is not None and mask_count not in IP_MANAGER_SUPPORTED_MASK_COUNTS:
            return self.to_json(False, _ip_manager_unsupported_mask_message(mask_count, kwargs.get("subnet_mask")))

        body = {k: kwargs.get(k) for k in IP_MANAGER_SUBNET_FIELDS if kwargs.get(k) not in [None, ""]}

        status, data, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "子网ID(后续修改/扫描/删除使用)",
            "name": "子网名称",
            "subnet_addr": "子网地址",
            "subnet_mask": "子网掩码",
            "description": "描述",
            "vlan_name": "VLAN名称",
            "location": "位置",
            "ip_manager.id": "所属分组ID",
            "ip_manager.name": "所属分组名称",
            "controller.id": "控制器ID",
            "controller.name": "控制器名称",
            "scan_status": "扫描状态({})".format(IP_MANAGER_SCAN_STATUS),
            "add_type": "添加方式(custom:自定义添加 csv:Excel导入)",
            "timeout": "扫描超时时间(秒)",
            "ip_total_count": "IP总数",
            "ip_used_count": "已使用数量",
            "ip_available_count": "可用数量",
            "usage_rate": "使用率(%)",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_update_ip_manager_subnet(self, **kwargs):
        """IP地址管理 - 修改子网（仅支持 C 类网段掩码：/24 ~ /31，对应 ESB 组件 put_ip_manager_subnet）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)

        # 仅支持 C 类网段掩码，前置校验避免发起必然失败的请求（后端同样会校验）
        mask_count = _ip_manager_mask_count(kwargs.get("subnet_addr"), kwargs.get("subnet_mask"))
        if mask_count is not None and mask_count not in IP_MANAGER_SUPPORTED_MASK_COUNTS:
            return self.to_json(False, _ip_manager_unsupported_mask_message(mask_count, kwargs.get("subnet_mask")))

        keys = ["id"] + IP_MANAGER_SUBNET_FIELDS
        body = {k: kwargs.get(k) for k in keys if kwargs.get(k) not in [None, ""]}

        # 注意：ESB 通道对数据库中已注册的通道仅放行 GET/POST（见 esb/channel/base.py），
        # 直接发 PUT 会被 ESB 路由 404，因此这里统一以 POST 方式调用该组件，
        # 由组件内部再以 PUT 请求管控平台后端。
        status, data, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "子网ID",
            "name": "子网名称",
            "subnet_addr": "子网地址",
            "subnet_mask": "子网掩码",
            "description": "描述",
            "vlan_name": "VLAN名称",
            "location": "位置",
            "ip_manager.id": "所属分组ID",
            "ip_manager.name": "所属分组名称",
            "controller.id": "控制器ID",
            "controller.name": "控制器名称",
            "scan_status": "扫描状态({})".format(IP_MANAGER_SCAN_STATUS),
            "add_type": "添加方式(custom:自定义添加 csv:Excel导入)",
            "timeout": "扫描超时时间(秒)",
            "ip_total_count": "IP总数",
            "ip_used_count": "已使用数量",
            "ip_available_count": "可用数量",
            "usage_rate": "使用率(%)",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_delete_ip_manager_subnet(self, **kwargs):
        """IP地址管理 - 删除子网（支持批量，子网下的IP地址会一并删除）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        body = {}
        if kwargs.get("id") not in [None, ""]:
            body["id"] = kwargs.get("id")

        # 注意：ESB 通道仅放行 GET/POST，DELETE 会被 ESB 路由 404，故以 POST 方式调用该组件，
        # 由组件内部再以 DELETE 请求管控平台后端。
        status, data, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "deleted_id_list": "已删除的子网ID列表",
            "not_exists_id_list": "不存在未删除的子网ID列表",
            "deleted_ip_count": "一并删除的IP地址数量",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_scan_ip_manager_subnet(self, **kwargs):
        """IP地址管理 - 发起/停止子网扫描（scan_type: ip 发起扫描，ip_stop 停止扫描）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 60)
        body = {}
        if kwargs.get("id") not in [None, ""]:
            body["id"] = kwargs.get("id")
        if kwargs.get("scan_type"):
            body["scan_type"] = kwargs.get("scan_type")

        status, data, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "cache_key": "扫描缓存key(查询扫描状态时使用)",
            "task_id": "扫描任务ID",
            "scan_status": "扫描状态({})".format(IP_MANAGER_SCAN_STATUS),
            "scan_message": "扫描信息",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_get_ip_manager_subnet_scan(self, **kwargs):
        """IP地址管理 - 获取子网扫描状态与扫描结果统计"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        params = {}
        for key in ["id", "cache_key"]:
            if kwargs.get(key) not in [None, ""]:
                params[key] = kwargs.get(key)

        status, data, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "子网ID",
            "name": "子网名称",
            "subnet_addr": "子网地址",
            "subnet_mask": "子网掩码",
            "scan_status": "扫描状态({})".format(IP_MANAGER_SCAN_STATUS),
            "scan_message": "扫描信息",
            "last_scan_time": "最后扫描时间",
            "ip_total_count": "IP总数",
            "ip_used_count": "已使用数量",
            "ip_available_count": "可用数量",
            "ip_transient_count": "瞬态数量",
            "ip_not_scanned_count": "未扫描数量",
            "elapsed": "扫描耗时",
            "cache_key": "扫描缓存key",
            "run_state": "扫描任务运行标记",
            "is_running": "是否正在扫描",
        }
        return self._rows_to_result(data, headers, mess)

    def opsany_control_get_ip_manager_address(self, **kwargs):
        """IP地址管理 - 获取IP地址列表 / IP地址详情（传 id）"""
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        keys = ["id", "ip_manager", "state", "ip_address", "current", "pageSize"]
        params = {k: kwargs.get(k) for k in keys if kwargs.get(k) not in [None, ""]}

        status, data, mess = self.call(fun_name, "GET", params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        headers = {
            "id": "IP地址ID",
            "ip_address": "IP地址",
            "state": "IP状态({})".format(IP_MANAGER_IP_STATE),
            "host_name": "主机名",
            "mac_address": "MAC地址",
            "mac_addr_type": "MAC地址类型",
            "vendor": "供应商",
            "state_reason": "状态原因",
            "state_reason_ttl": "状态原因存活时间",
            "ip_manager.id": "所属子网ID",
            "ip_manager.name": "所属子网名称",
        }
        return self._rows_to_result(data, headers, mess)
