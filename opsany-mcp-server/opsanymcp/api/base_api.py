import json
import urllib3
urllib3.disable_warnings()
from requests import request


class APIEndpoints:
    """
    ESB compapi 路径表。

    ⚠️ 命名契约（改任一工具时必须同时改三处，漏一处只在运行期才报错）：
      1. 本类属性名 —— 必须与「工具名」和「API 方法名」逐字相同
      2. `opsanymcp/api/{系统}_api.py` 里的方法名
      3. `tool_list.py` 里的工具定义
    因为 `BaseObj.run` 用 `getattr(self, self.name)` 分发方法，方法内再用
    `inspect.currentframe().f_code.co_name` 取函数名，最后 `getattr(APIEndpoints, fun_name)`
    取路径 —— 差一个字符就会命中「API(APIEndpoints)未定义」。
    自检入口：`python tests/audit_tools.py`
    """

    url_startswith = "/api/c/compapi/"

    cmdb = url_startswith + "cmdb/"
    rbac = url_startswith + "rbac/"
    control = url_startswith + "control/"
    workbench = url_startswith + "workbench/"
    job = url_startswith + "job/"
    prom = url_startswith + "prom/"
    event = url_startswith + "event/"
    kbase = url_startswith + "kbase/"

    check_api_token = "/login/accounts/is_login/"

    # ---- 资源平台（cmdb） ----
    opsany_cmdb_api_resources = cmdb + "get_cmdb_model_tree/"
    opsany_cmdb_get_resource_fields = cmdb + "get_model_field/"

    opsany_cmdb_get_model_group = cmdb + "get_model_group/"

    opsany_cmdb_get_model = cmdb + "model_get/"
    opsany_cmdb_create_model = cmdb + "model_create/"
    opsany_cmdb_update_model = cmdb + "model_update/"
    opsany_cmdb_delete_model = cmdb + "model_delete/"

    opsany_cmdb_get_resource = cmdb + "model_data_get/"
    # 字段的增删改：组件文件名是 model_field_{create,update,delete}
    opsany_cmdb_create_model_fields = cmdb + "model_field_create/"
    opsany_cmdb_update_model_field = cmdb + "model_field_update/"
    opsany_cmdb_delete_model_field = cmdb + "model_field_delete/"

    opsany_cmdb_create_resource = cmdb + "model_data_create/"
    opsany_cmdb_update_resource = cmdb + "model_data_update/"
    opsany_cmdb_delete_resource = cmdb + "model_data_delete/"

    opsany_cmdb_get_can_add_link_inst_list = cmdb + "get_link_inst/"
    opsany_cmdb_get_resource_link_inst_fields_and_count = cmdb + "get_model_rel_field/"
    opsany_cmdb_get_resource_link_inst_list = cmdb + "get_inst_by_rel_data/"
    opsany_cmdb_resource_add_link_inst = cmdb + "update_link_inst/"
    opsany_cmdb_resource_remove_link_inst = cmdb + "update_link_inst/"
    # 关系图谱：谓词词表 / 关系定义 / 实例邻居（Agent 做多跳分析用）
    opsany_cmdb_relation_types = cmdb + "relation-types/"
    opsany_cmdb_link_relations = cmdb + "link-relations/"
    opsany_cmdb_graph_neighbors = cmdb + "graph-neighbors/"

    opsany_cmdb_resource_auth_get = cmdb + "resource_auth_get/"
    opsany_cmdb_resource_auth_create = cmdb + "resource_auth_create/"
    opsany_cmdb_resource_auth_update = cmdb + "resource_auth_update/"
    opsany_cmdb_resource_auth_delete = cmdb + "resource_auth_delete/"
    opsany_cmdb_resource_auth_user_bind_get = cmdb + "resource_auth_user_bind_get/"
    opsany_cmdb_resource_auth_bind_user = cmdb + "resource_auth_bind_user/"
    opsany_cmdb_resource_auth_user_bind = cmdb + "resource_auth_user_bind/"
    opsany_cmdb_resource_auth_user_unbind = cmdb + "resource_auth_user_unbind/"

    # ---- 用户管理（rbac） ----
    opsany_rbac_get_or_search_all_user = opsany_rbac_get_my_user_info = rbac + "get_all_user/"
    opsany_rbac_create_user = rbac + "post_create_user/"
    opsany_rbac_delete_user = rbac + "post_delete_user/"
    opsany_rbac_update_user = rbac + "post_update_user/"
    # 仅供服务端探测平台授权版本使用，不注册为 MCP 工具
    opsany_rbac_auth_config = rbac + "get_user_rbac_auth_config/"

    # ---- 管控平台（control） ----
    opsany_monitor_alert_info = control + "problem_info/"
    opsany_control_get_managed_host_list = control + "get_control_agent_info/"
    opsany_control_get_controller_list = control + "get_controller_proxy/"
    opsany_control_get_host_group_list = control + "get_agent_group_list/"
    opsany_control_get_zabbix_list = control + "get_zabbix_server_list/"
    opsany_control_get_prometheus_list = control + "post_prom_tree_to_prom/"
    opsany_control_get_dashboard_list = control + "get_grafana_dashboard_list/"
    opsany_control_get_zabbix_temp_list = control + "get_zabbix_template_list/"
    opsany_control_create_host = control + "post_create_host/"

    opsany_control_get_ip_manager_group = control + "get_ip_manager_group/"
    opsany_control_get_ip_manager_options = control + "get_ip_manager_options/"
    opsany_control_get_ip_manager_subnet = control + "get_ip_manager_subnet/"
    opsany_control_create_ip_manager_subnet = control + "post_ip_manager_subnet/"
    opsany_control_update_ip_manager_subnet = control + "put_ip_manager_subnet/"
    opsany_control_delete_ip_manager_subnet = control + "delete_ip_manager_subnet/"
    opsany_control_scan_ip_manager_subnet = control + "post_ip_manager_subnet_scan/"
    opsany_control_get_ip_manager_subnet_scan = control + "get_ip_manager_subnet_scan/"
    opsany_control_get_ip_manager_address = control + "get_ip_manager_address/"

    # ---- 工作台/作业平台/应用监控/稳定性平台/知识库 ----
    opsany_workbench_work_order_inst = workbench + "get_work_order_inst/"
    opsany_workbench_work_order_folder = workbench + "get_work_order_temp_folder_list/"
    opsany_workbench_work_order_temp = workbench + "get_work_order_temp_list/"
    opsany_workbench_work_order_submit = workbench + "work_order_submit/"

    opsany_job_get_tool_market_list = opsany_job_get_job_list = opsany_job_get_script_list = job + "get_tool_market_list/"
    opsany_job_run_job_by_id = job + "run_job_by_id/"
    opsany_job_run_script_by_id = job + "run_script_by_id/"
    opsany_job_run_script_by_script = job + "run_script_by_script/"
    opsany_job_get_run_result_by_log_id = job + "get_run_result_by_log_id/"
    opsany_job_create_script_library = job + "script_library_create/"

    opsany_prom_alert_info = prom + "get_alert/"
    opsany_event_alert_info = event + "get_event_alert/"
    opsany_kbase_read_kbase_list = kbase + "kbase_list/"
    opsany_kbase_read_kbase_article = kbase + "kbase_article/"


class BaseObj:
    def __init__(self, name, config, username=None, api_token=None):
        self.name = name
        self.username = username
        self.api_token = api_token

        self.api_service = config.get("apiService") or {}
        self.url = self.api_service.get("url")
        self.licence = self.api_service.get("licence")
        self.super_username = self.api_service.get("super_username")
        self.bk_username = username
        self.is_bk_username = False
        self.bk_role = 0
        self.headers = {"Content-Type": "application/json; charset=utf-8", "User-Agent": "OpsAny MCP Server v2.3.3"}
        self.bk_app_code = self.api_service.get("bk_app_code")
        self.bk_app_secret = self.api_service.get("bk_app_secret")

        self.resource_id_default_field = config.get('resourceIdDefaultField') or "code,VISIBLE_NAME,name"
        self.resource_id_field_search = config.get('resourceIdFieldSearch') or False
        self.real_data_type = config.get('realDataType') or "table_header"
        self.base_params = {"username": self.username}
        self.request_status, self.request_message = self._check_user()

    def _check_user(self):
        if not self.username:
            return False, "MCP Client headers缺少参数用户名(username)"
        if not self.api_token:
            return False, "MCP Client headers缺少参数APIToken(user-api-token), 工作台-个人设置-API Token"

        check_url = APIEndpoints.check_api_token
        params = {"bk_token": self.api_token, "request_api_from": "esb", "username": self.bk_username}
        err_title = "用户认证失败: {}"
        try:
            url = str(self.url) + check_url
            res = request("GET", url, data={}, params=params, headers=self.headers, timeout=5, verify=False)
            try:
                json_data = res.json()
                message = json_data.get("message") or "Success"
                if json_data.get("result"):
                    user_dict = json_data.get("data") or {}
                    if isinstance(user_dict, dict):
                        if self.bk_username == user_dict.get("username"):
                            self.bk_role = user_dict.get("bk_role") or 0
                            return True, message
                        else:
                            return False, err_title.format("无效的令牌，请检查后重试！")
                    else:
                        return False, err_title.format(message)
                else:
                    return False, err_title.format(message) + "(工作台-个人设置-API Token，创建并获取Token)"
            except Exception:
                return False, err_title.format(str(res.content.decode()))
        except Exception as e:
            return False, err_title.format(str(e))

    # ------------------------------------------------------------------ #
    # 返回结果转换：统一 realDataType 的两种输出形态
    # ------------------------------------------------------------------ #
    @staticmethod
    def flatten_row(item, parent_key=""):
        """
        把嵌套 dict 拍平成点号键（如 controller.id、ip_manager.name），
        使 columns 里的 'a.b' 与 rows 里的键能真正对上。
        列表不做展开，保持原结构（如 step_list、children）。
        """
        flat = {}
        for key, value in item.items():
            full_key = "{}.{}".format(parent_key, key) if parent_key else key
            if isinstance(value, dict):
                flat.update(BaseObj.flatten_row(value, full_key))
            else:
                flat[full_key] = value
        return flat

    @staticmethod
    def split_page_data(data):
        """
        规整后端返回，返回 (row_list, total)：
        - {"current":1,"pageSize":10,"total":5,"data":[...]} → (data, 5)
        - dict → ([dict], None)
        - list → (list, None)
        - 其他 → (None, None)
        """
        total = None
        if isinstance(data, dict) and isinstance(data.get("data"), list):
            total = data.get("total")
            data = data.get("data")
        if isinstance(data, dict):
            data = [data]
        if not isinstance(data, list):
            return None, total
        return data, total

    def _rows_to_result(self, data, headers, mess, flatten=True, empty_msg="获取当前资源数据为空"):
        """
        统一结果转换：
        - realDataType=table_header（默认）：{"columns": {英文:中文}, "rows": [...]}
        - 其他：以中文为键的结果列表
        flatten=True 时先拍平嵌套 dict，保证 rows 的键与 headers 的键一致。
        """
        if data is None or data == [] or data == {}:
            return self.to_json(False, empty_msg, data)

        row_list, total = self.split_page_data(data)
        if row_list is None:
            # 非行结构（纯 dict 配置、字符串等），原样返回
            return self.to_json(True, mess, data)
        if not row_list:
            return self.to_json(False, empty_msg, data)
        if flatten:
            row_list = [self.flatten_row(i) for i in row_list if isinstance(i, dict)]

        if self.real_data_type == "table_header":
            result = {"columns": headers, "rows": row_list}
            if total is not None:
                result["total"] = total
        else:
            result = []
            for row in row_list:
                if isinstance(headers, dict):
                    result.append({cn: self._cell_text(row.get(en)) for en, cn in headers.items()})
                else:
                    result.append(row)
            if total is not None:
                mess = "{} (共{}条)".format(mess, total)
        return self.to_json(True, mess, result)

    @staticmethod
    def _cell_text(value):
        if value is None:
            return ""
        if isinstance(value, (dict, list)):
            return json.dumps(value, ensure_ascii=False)
        return str(value)

    def _require(self, **fields):
        """必填参数校验，缺失返回错误 JSON，通过返回 None"""
        missing = [k for k, v in fields.items() if v is None or v == ""]
        if missing:
            return self.to_json(False, "参数 {} 必传！".format("、".join(missing)))
        return None

    def _base_run(self, fun_name, method, params, body, headers, kwargs):
        """简化版公共执行流程：一次请求 + 统一结果转换"""
        tool_timeout = kwargs.pop("tool_timeout", 60)
        status, data, mess = self.call(fun_name, method, params=params, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        if self.real_data_type == "table_header":
            result = {"columns": headers, "rows": data}
        elif isinstance(data, dict) and headers:
            result = {cn: self._cell_text(data.get(en)) for en, cn in headers.items()}
        else:
            result = data
        return self.to_json(True, mess, result)

    def call(self, url_fun, method, params=None, body=None, headers=None, timeout=None):
        """
        统一请求 ESB compapi。

        ⚠️ 与 ESB 参数解析实现对齐（paas/esb/common/base_utils.get_request_params）：
          - GET 方法：只读取 query string，请求 body 被完全忽略
          - 其他方法：只读取 JSON body，query string 被完全忽略
        因此这里按 method 把「params + body」合并到会被读取的那一侧，
        避免调用方把参数放错位置后在传输层被静默丢弃。
        同时不再就地修改调用方传入的 dict / self.headers（原实现会污染入参）。
        """
        if not timeout:
            timeout = 30
        method = (method or "GET").upper()

        url_path = getattr(APIEndpoints, url_fun, None)
        if not url_path:
            return False, [], f"HTTP 请求失败: 工具 {url_fun}中函数API(APIEndpoints)未定义！"

        url = str(self.url) + url_path
        base_params = {
            "bk_app_code": self.bk_app_code,
            "bk_app_secret": self.bk_app_secret,
        }
        req_headers = dict(headers or self.headers)
        if self.is_bk_username:
            base_params["bk_username"] = self.bk_username
        else:
            # ESB 的 UserAuthValidator 依据 bk_token(bk_username) 判定用户身份，
            # 必须随「会被读取的那一侧」一起发送，否则报 User authentication failed
            base_params["bk_token"] = self.api_token
            req_headers["Cookie"] = f"bk_token={self.api_token};opsany_language=chinese_simplified"

        merged = dict(params or {})
        merged.update(body or {})
        merged.update(base_params)

        if method == "GET":
            req_params, req_body = merged, None
        else:
            # POST/PUT/DELETE 由组件内部转发，参数必须走 body
            req_params, req_body = dict(base_params), merged

        try:
            res = request(method, url,
                          data=json.dumps(req_body) if req_body is not None else None,
                          params=req_params, headers=req_headers, timeout=timeout, verify=False)
            try:
                json_data = res.json()
            except Exception:
                return False, [], f"HTTP 响应解析失败: {res.content.decode()}"
            if not json_data.get("result"):
                return False, [], json_data.get("message")
            return True, json_data.get("data"), json_data.get("message") or "Success"
        except Exception as e:
            return False, [], f"HTTP 请求失败: {str(url)} {str(e)}"

    def to_json(self, success=False, msg="", result=None, ensure_ascii=False, indent=4):
        res_data = {"success": success, "error": msg, "data": result}
        return json.dumps(res_data, ensure_ascii=ensure_ascii, indent=indent)

    def run(self, arguments: dict):
        fun = getattr(self, self.name, None)
        if fun:
            try:
                return fun(**arguments)
            except Exception as e:
                return self.to_json(False, f"Tool {self.name} error, arguments {arguments}, msg: {e}")
        return self.to_json(False, f"Unknown OpsAny Tool: {self.name}")
