import inspect

from opsanymcp.api.base_api import BaseObj


class RbacApi(BaseObj):

    user_headers = {
        "id": "用户ID",
        "username": "用户名",
        "chname": "中文名称",
        "phone": "联系电话",
        "email": "电子邮箱",
        "department_id": "部门ID",
        "position": "所任职位",
        "description": "用户描述",
        "joined_time": "创建时间",
        "bk_role": "用户类型(0: 普通用户 1: 管理员 2: 开发者)",
        "is_activate": "账号状态(True:启用 False:禁用)",
    }

    extend_headers = {
        "dep_full_name": "所属完整部门",
        "dep_name": "所属部门",
        "google_auth_status": "开启MFA认证(True:启用 False:禁用))",
        "google_auth_seven_days_free": "MFA开启7天免认证(True:启用 False:禁用)",
        "auth_folder_name": "用户组织目录",
        "auth_type": "认证类型",
        "auth_type_name": "认证类型名称",
        "domain": "登录域",
    }

    def _user_headers(self, extend=False):
        """按需叠加扩展字段表头（返回副本，避免污染类属性）"""
        headers = dict(self.user_headers)
        if extend:
            headers.update(self.extend_headers)
        return headers

    def opsany_rbac_get_or_search_all_user(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 30)
        limit = kwargs.get("limit")
        try:
            limit = int(limit) or 100
        except Exception:
            limit = 100
        if self.bk_role not in [1]:
            return self.to_json(False, "只有管理员权限可以获取到全部用户信息！")
        extend = kwargs.get("extend")
        params = {
            "bk_username": self.super_username,
            "username": kwargs.get("username"),
            "chname": kwargs.get("chname"),
            "search_username": kwargs.get("search_username"),
            "search_chname": kwargs.get("search_chname"),
            "search_username_or_chname": kwargs.get("search_username_or_chname"),
            "extend": extend,
        }
        status, user_list, mess = self.call(fun_name, "GET", params=params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)

        if isinstance(user_list, list) and limit and len(user_list) > limit:
            # 平台用户可能上千，全量返回会严重消耗上下文；截断时显式告知调用方
            mess = "{}（共 {} 条，已按 limit={} 截断，需要更多请调大 limit 或使用搜索参数）".format(
                mess, len(user_list), limit)
            user_list = user_list[:limit]
        return self._rows_to_result(user_list, self._user_headers(extend), mess, flatten=False)

    def opsany_rbac_get_my_user_info(self, **kwargs):
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 60)
        extend = kwargs.get("extend")
        params = {
            "bk_username": self.super_username,
            "username": self.bk_username,
            "extend": extend,
        }
        status, user_list, mess = self.call(fun_name, "GET", params=params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        return self._rows_to_result(user_list, self._user_headers(extend), mess, flatten=False)

    def _write_users(self, fun_name, kwargs, action, timeout_default=60):
        """创建/修改/删除用户的公共流程：入参都是 user_info_list"""
        tool_timeout = kwargs.pop("tool_timeout", timeout_default)
        body = {"user_info_list": kwargs.get("user_info_list")}
        status, user_list, mess = self.call(fun_name, "POST", params={}, body=body, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        result_headers = {
            "success_dict": "{}成功信息".format(action),
            "error_dict": "{}失败信息".format(action),
        }
        return self._rows_to_result(user_list, result_headers, mess, flatten=False)

    def opsany_rbac_create_user(self, **kwargs):
        return self._write_users(inspect.currentframe().f_code.co_name, kwargs, "创建")

    def opsany_rbac_update_user(self, **kwargs):
        return self._write_users(inspect.currentframe().f_code.co_name, kwargs, "修改")

    def opsany_rbac_delete_user(self, **kwargs):
        return self._write_users(inspect.currentframe().f_code.co_name, kwargs, "删除")

    def opsany_rbac_auth_config(self, **kwargs):
        """
        获取平台授权类型（仅供服务端探测 licence，不注册为 MCP 工具）。
        注意：必须先判断请求状态，失败时 call 返回的 data 是 []，直接 .get 会抛异常。
        """
        fun_name = inspect.currentframe().f_code.co_name
        tool_timeout = kwargs.pop("tool_timeout", 60)
        params = {
            "bk_username": self.super_username,
            "username": "admin",
            "data_type": "licence_type",
        }
        status, data_dict, mess = self.call(fun_name, "GET", params=params, body={}, timeout=tool_timeout)
        if not status:
            return self.to_json(False, mess)
        if not isinstance(data_dict, dict):
            return self.to_json(False, "获取平台授权信息失败: 返回结构异常 {}".format(data_dict))
        result = {"columns": {"licence_type": "平台授权类型"},
                  "rows": {"licence_type": data_dict.get("licence_type")}}
        return self.to_json(True, mess, result)
