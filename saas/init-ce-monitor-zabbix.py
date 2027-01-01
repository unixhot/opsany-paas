#! /usr/bin/python3
# -*- coding: utf8 -*-
import os
import sys

import requests
import json
import urllib3

sys.path.append(os.path.dirname(os.path.abspath(__file__)))

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
import argparse


class ZabbixApi:
    def __init__(self, username, password, url, zabbix_version):
        self.username = username
        self.password = password
        self.url = url
        self.zabbix_version = zabbix_version
        self.session = self.login()
        self.link_status = self.test_link()

    def test_link(self):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        body = {
            "jsonrpc": "2.0",
            "method": "apiinfo.version",
            "params": [],
            "id": 1
        }
        a = self._post(session, body)
        if a.status_code == 200:
            if a.json().get("result"):
                return a.json().get("result")
            else:
                return ""
        return ""

    def _post(self, session, body):
        """统一请求入口。Zabbix 8.0 移除了请求体中的 auth 字段，改用
        Authorization: Bearer <token> 请求头认证；7.0 及以前沿用 body auth。"""
        if self.zabbix_version == "8.0":
            body.pop("auth", None)
            session.headers.update({"Authorization": "Bearer " + str(self.session)})
        return session.post(self.url, data=json.dumps(body), verify=False)

    def login(self):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        body = {
            "jsonrpc": "2.0",
            "method": "user.login",
            "params": {
                # "user": self.username,  通过版本决定参数
                "password": self.password
            },
            "id": 1,
            "auth": None
        }
        if self.zabbix_version in ["6.4", "7.0", "8.0"]:
            body["params"]["username"] = self.username
        else:  # 5.0  6.0
            body["params"]["user"] = self.username
        if self.zabbix_version == "8.0":
            # 8.0 移除了请求体 auth 字段（登录前无 token，也不走 _post：
            # 此时 self.session 尚未赋值，_post 拼 Bearer 头会 AttributeError）
            body.pop("auth", None)
        a = session.post(self.url, data=json.dumps(body), verify=False)
        if a.status_code == 200:
            if a.json().get("result"):
                return a.json().get("result")
            else:
                return ""
        return ""

    def get_admin_user_group_id(self):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            body = {
                "jsonrpc": "2.0",
                "method": "usergroup.get",
                "params": {

                },
                "auth": self.session,
                "id": 1
            }
            a = self._post(session, body)
            if a.json().get("result"):
                admin_group_id_list = [obj.get("usrgrpid") for obj in a.json().get("result") if
                                       obj.get("name") == "Zabbix administrators"]
                return admin_group_id_list[0] if admin_group_id_list else None
            else:
                return None
        return None

    def create_admin_user(self, admin_group_id, zabbix_api_username, zabbix_api_password):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            body = {
                "jsonrpc": "2.0",
                "method": "user.create",
                "params": {
                    # "username": zabbix_api_username,  通过版本决定参数
                    "passwd": zabbix_api_password,
                    # "roleid": 3,
                    # "type": 3,
                    "usrgrps": [
                        {
                            "usrgrpid": admin_group_id
                        }
                    ]
                },
                "auth": self.session,
                "id": 1
            }
            if self.zabbix_version in ["6.0", "6.4", "7.0", "8.0"]:
                body["params"]["username"] = zabbix_api_username
                body["params"]["roleid"] = 3
            else:  # 5.0
                body["params"]["alias"] = zabbix_api_username
                body["params"]["type"] = 3
            a = self._post(session, body)
            if a.json().get("result"):
                return a.json().get("result")
            else:
                return None
        return None

    def update_user_password(self, user_id, new_password):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            body = {
                "jsonrpc": "2.0",
                "method": "user.update",
                "params": {
                    "userid": str(user_id),
                    # "passwd": new_password
                },
                "auth": self.session,
                "id": 1
            }
            if self.zabbix_version in ["6.4", "7.0", "8.0"]:
                body["params"]["current_passwd"] = self.password
                body["params"]["passwd"] = new_password
            else:  # 5  6
                body["params"]["passwd"] = new_password
            a = self._post(session, body)
            if a.json().get("result"):
                return a.json().get("result")
            else:
                return None
        return None

    def get_admin_user_id(self):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            body = {
                "jsonrpc": "2.0",
                "method": "user.get",
                "params": {
                    "output": "extend"
                },
                "auth": self.session,
                "id": 1
            }
            a = self._post(session, body)
            username_key = "username" if self.zabbix_version in ["7.0", "8.0", "6.4", "6.0"] else "alias"  # 5.0
            if a.json().get("result"):
                user_id_list = [user_obj.get("userid") for user_obj in a.json().get("result") if
                                user_obj.get(username_key) == "Admin"]
                admin_user_id = user_id_list[0] if user_id_list else None
                return admin_user_id
            else:
                return None
        return None

    def get_user_id_by_name(self, username):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            username_key = "username" if self.zabbix_version in ["7.0", "8.0", "6.4", "6.0"] else "alias"  # 5.0
            body = {
                "jsonrpc": "2.0",
                "method": "user.get",
                "params": {
                    "output": ["userid", username_key],
                    "filter": {username_key: username}
                },
                "auth": self.session,
                "id": 1
            }
            a = self._post(session, body)
            if a.json().get("result"):
                user_id_list = [obj.get("userid") for obj in a.json().get("result")]
                return user_id_list[0] if user_id_list else None
            return None
        return None

    def _get_hostinterface_by_hostids(self, hostid):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            body = {
                "jsonrpc": "2.0",
                "method": "hostinterface.get",
                "params": {
                    # "output": ["interfaceid", "hostid"],
                    "hostids": hostid
                },
                "auth": self.session,
                "id": 1
            }
            a = self._post(session, body)
            if a.json().get("result"):
                return a.json().get("result")[0]
            else:
                return None
        return None

    def update_base_host_info(self, host_id, ip):
        session = requests.session()
        session.headers.update({
            'Content-Type': 'application/json-rpc',
            'User-Agent': 'python/pyzabbix',
            'Cache-Control': 'no-cache'
        })
        if self.session:
            interface_dict = self._get_hostinterface_by_hostids(host_id) or dict()
            interfaceid = interface_dict.get("interfaceid", "")
            body = {
                "jsonrpc": "2.0",
                "method": "host.update",
                "params": {
                    "hostid": host_id,
                    "host": default_zabbix_host_name,
                    "name": default_zabbix_host_name,
                    "templates": [
                        # {"templateid": "10047"},
                        # {"templateid": "10343"}
                    ],
                    "interfaces": [
                        {
                            "interfaceid": interfaceid,
                            "type": 1,
                            "main": 1,
                            "useip": 1,
                            "ip": ip,
                            "dns": "",
                            "port": "10050",
                        }
                    ]
                },
                "auth": self.session,
                "id": 1
            }
            if self.zabbix_version in ["6.0", "6.4", "7.0", "8.0"]:
                body["params"]["templates"] = [{"templateid": "10047"}, {"templateid": "10343"}]
            else:  # 5.0
                body["params"]["templates"] = [{"temp_id": "10047"}, {"temp_id": "10343"}]
            res = self._post(session, body)
            if res.json().get("result"):
                return res.json().get("result")["hostids"][0]
            else:
                return None


class OpsAnyApi:
    def __init__(self, paas_domain, username, password):
        self.paas_domain = paas_domain
        self.session = requests.Session()
        self.session.headers.update({'referer': paas_domain})
        self.session.verify = False
        self.username = username
        self.password = password
        self.login_url = self.paas_domain + "/login/api/v3/login/"
        self.status, self.token, self.csrfmiddlewaretoken = self.login()

    def login(self, verify_code=""):
        try:
            json_data = {"username": self.username, "password": self.password, "verify_code": verify_code, "auth_type": "1"}
            resp = self.session.post(self.login_url, data=json.dumps(json_data), verify=False)
            try:
                res_json = resp.json()
                if resp.status_code != 200:
                    return False, res_json, ""
                bk_token = (res_json.get("data") or {}).get("bk_token")
                code = res_json.get("code")
                message = res_json.get("message")
                if bk_token:
                    return True, bk_token, resp.cookies.get("bklogin_csrftoken")
                elif code != 200:
                    return False, message, ""
                else:
                    return False, res_json, ""
            except Exception as e:
                return False, str(resp.content.decode()), ""
        except Exception as e:
            return False, str(e), ""

    def get_admin_user_id(self):
        API = "/login/api/v2/get_batch_users/"
        URL = self.paas_domain + API
        data = {
            "bk_username_list": [self.username],
            "bk_token": self.token
        }
        response = self.session.post(url=URL, data=json.dumps(data), verify=False)
        data = response.json()
        if data.get("result"):
            return data.get("data").get(self.username).get("bk_username"), data.get("data").get(self.username).get("id")
        else:
            return None, "获取用户ID失败"

    def create_controller_zabbix(self, create_data):
        # TEST DATA  /t/ -> /o/
        API = "/o/control/api/control/v0_1/controller-init/"
        url = self.paas_domain + API
        res = self.session.post(url, json=create_data, verify=False)
        if res.status_code == 200:
            if str(res.json().get("code", "")) == "200":
                # API请求成功
                return True, res.json().get("data", "")
            else:
                # API请求失败
                return False, res.json().get("message")
        else:
            # 连接API失败
            return False, "API连接不成功，请检查API地址{}".format(url)


class Run:
    def __init__(self, paas_domain, private_ip, paas_username, paas_password, zabbix_ip, zabbix_password,
                 zabbix_version, zabbix_api_password, modify_zabbix_password=None):
        self.paas_domain = self.handle_domain(paas_domain)
        self.private_ip = self.handle_domain(private_ip)
        self.paas_username = paas_username if paas_username else default_paas_username
        self.paas_password = paas_password if paas_password else default_paas_password
        self.zabbix_ip = zabbix_ip if zabbix_ip else self.handle_domain(private_ip)
        self.zabbix_password = zabbix_password if zabbix_password else default_zabbix_password
        self.zabbix_version = zabbix_version
        self.zabbix_api_password = zabbix_api_password if zabbix_api_password else default_zabbix_api_password
        self.zabbix_api_username = default_zabbix_api_username
        self.data_source_name = default_data_source_name
        self.modify_zabbix_password = modify_zabbix_password
        self.opsany_api_obj = OpsAnyApi("https://" + self.paas_domain, self.paas_username, self.paas_password)

    def handle_domain(self, domain):
        """
        http://xxx.xxx.xx/
        https://xxx.xxx.xx/
        xxx.xxx.xxx.xxx
        xxxx.xxxx.xxx
        -> xxx.xxx.xxx.xxx
        """
        if domain.startswith("http://") or domain.startswith("https://"):
            domain = domain.split("http://")[-1] if domain.startswith("http://") else domain.split("https://")[-1]
            if len(domain.split("/")) > 1:
                domain = domain.split("/", 1)[0]
                return domain
            else:
                return domain
        else:
            return domain

    def init_zabbix(self):
        try:
            status = True
            default_zabbix_username = "Admin"
            try:
                zabbix_api_url = "http://" + self.zabbix_ip + ":8006/api_jsonrpc.php"
                zabbix_obj = ZabbixApi(default_zabbix_username, self.zabbix_password, zabbix_api_url, self.zabbix_version)
            except:
                zabbix_api_url = "http://" + self.private_ip + ":8006/api_jsonrpc.php"
                zabbix_obj = ZabbixApi(default_zabbix_username, self.zabbix_password, zabbix_api_url, self.zabbix_version)
            # 幂等登录：Admin 出厂密码已被上次初始化改掉时（重复安装/重跑），
            # 用目标密码重试；命中则跳过改密步骤
            already_modified = False
            if not zabbix_obj.session and self.modify_zabbix_password:
                try:
                    zabbix_obj = ZabbixApi(default_zabbix_username, self.modify_zabbix_password, zabbix_api_url, self.zabbix_version)
                except:
                    zabbix_obj = ZabbixApi(default_zabbix_username, self.modify_zabbix_password, zabbix_api_url, self.zabbix_version)
                if zabbix_obj.session:
                    already_modified = True
            # 创建用户
            group_id = zabbix_obj.get_admin_user_group_id()
            if group_id:
                create_user_status = zabbix_obj.create_admin_user(group_id, self.zabbix_api_username, self.zabbix_api_password)
                if not create_user_status:
                    # 幂等：初始化用户已存在视为成功，继续后续步骤
                    if not zabbix_obj.get_user_id_by_name(self.zabbix_api_username):
                        status = False
                        return status, "创建初始化用户失败，用户可能已经存在"
            else:
                status = False
                return status, "用户名密码验证失败"
            update_host_res = zabbix_obj.update_base_host_info(default_zabbix_host_id, self.private_ip)
            if not update_host_res:
                print("更新主机失败")
            # 修改admin用户密码
            admin_user_id = zabbix_obj.get_admin_user_id()
            if self.modify_zabbix_password and not already_modified:
                update_password_status = zabbix_obj.update_user_password(admin_user_id, self.modify_zabbix_password)
                if not update_password_status:
                    status = False
                    return status, "更新Admin用户密码失败"
            return status, ""
        except Exception as e:
            return None, str(e)

    def create_controller_zabbix(self):
        controller_dict = {
            "name": self.data_source_name,
            "description": self.data_source_name,
            "built_in": True,
            "default": True,
            "zabbix_url": "http://" + self.zabbix_ip + ":8006/api_jsonrpc.php",
            "zabbix_username": self.zabbix_api_username,
            "zabbix_password": self.modify_zabbix_password,
            "version": self.zabbix_version,
        }
        if self.opsany_api_obj.token:
            status, message = self.opsany_api_obj.create_controller_zabbix(controller_dict)
            if status:
                return True, message
            else:
                return False, message
        else:
            return False, "OpsAny平台认证失败"

    def init_dashboard_datasource(self):
        """把 Zabbix 接入信息写入「监控面板」的数据源表（幂等）

        「监控面板」（仪表盘 → 监控面板）是 monitor 里的自研指标面板，
        它的数据源存在 monitor 自己的库里（monitor_dashboard_datasource），
        与控制器的「数据接入」各存一份，互不同步。

        全新安装不写这一条会怎样：面板列表有内容，但每张卡片都报
        「未配置 zabbix 数据源」，用户以为监控面板是坏的。
        已有 zabbix 类型数据源时直接跳过，不覆盖用户在页面上改过的地址/账号。
        """
        api = "/o/monitor/api/monitor/v0_1/dashboard-datasource/"
        # paas_domain 在 handle_domain 里已经被剥掉协议，这里要自己补回 https://
        domain = self.paas_domain
        if not domain.startswith("http"):
            domain = "https://" + domain
        url = domain + api
        try:
            payload = self.opsany_api_obj.session.get(url, verify=False).json()
        except Exception as exc:
            return False, "查询监控面板数据源失败：{}".format(exc)
        if str(payload.get("code", "")) != "200":
            return False, payload.get("message") or "查询监控面板数据源失败"

        exists = [
            item
            for item in (payload.get("data") or {}).get("list") or []
            if item.get("ds_type") == "zabbix"
        ]
        if exists:
            return True, "监控面板数据源已存在，跳过"

        data = {
            "name": self.data_source_name,
            "ds_type": "zabbix",
            "url": "http://" + self.zabbix_ip + ":8006",
            "username": self.zabbix_api_username,
            "password": self.zabbix_api_password,
            "is_default": True,
            "verify_ssl": False,
            "description": "安装初始化自动写入（与数据接入同源）",
        }
        try:
            payload = self.opsany_api_obj.session.post(url, json=data, verify=False).json()
        except Exception as exc:
            return False, "初始化监控面板数据源失败：{}".format(exc)
        if str(payload.get("code", "")) == "200":
            return True, "监控面板数据源初始化成功"
        return False, payload.get("message") or "初始化监控面板数据源失败"


def start(*args):
    run_obj = Run(*args)
    # 初始化Zabbix-创建用户改密码
    init_zabbix_status, init_zabbix_message = run_obj.init_zabbix()
    if not init_zabbix_status:
        print(f"[ERROR] Init zabbix error, error info: {init_zabbix_message}")
        return
    print("[SUCCESS] Init Zabbix User zabbixapi success")

    # 第一步：把 Zabbix 集成到管控平台（数据接入）
    create_controller_zabbix_status, create_controller_zabbix_message = run_obj.create_controller_zabbix()
    if not create_controller_zabbix_status:
        print(f"[ERROR] Create controller zabbix error, error info: {create_controller_zabbix_message}")
        return
    print("[SUCCESS] Create controller zabbix success")

    # 第二步：在监控平台写入「监控面板」数据源
    dashboard_ds_status, dashboard_ds_message = run_obj.init_dashboard_datasource()
    if not dashboard_ds_status:
        print(f"[ERROR] Init dashboard datasource error, error info: {dashboard_ds_message}")
        return
    print("[SUCCESS] " + str(dashboard_ds_message))

    print("[SUCCESS] ALL success")


def add_parameter():
    parameter = argparse.ArgumentParser()
    parameter.add_argument("--domain", help="Required parameters.", required=True)
    parameter.add_argument("--private_ip", help="Required parameters.", required=True)
    parameter.add_argument("--paas_username", help="OpsAny Username.", required=False)
    parameter.add_argument("--paas_password", help="OpsAny Password.", required=False)
    parameter.add_argument("--zabbix_ip", help="Zabbix Host IP.", required=False)
    parameter.add_argument("--zabbix_password", help="Zabbix Admin Password.", required=False)
    parameter.add_argument("--zabbix_version", help="Zabbix Version Support 5 6 6.4 7 8.", required=False)
    parameter.add_argument("--zabbix_api_password", help="Zabbix Api Password Init Control.", required=False)
    parameter.add_argument("--modify_zabbix_password", help="Modify Zabbix Admin Password.", required=False)
    parameter.parse_args()
    return parameter


if __name__ == '__main__':
    parameter = add_parameter()
    options = parameter.parse_args()
    default_data_source_name = "内置Zabbix Server"
    default_paas_username = "admin"
    default_zabbix_host_name = "opsany-server"
    default_zabbix_host_id = 10084
    default_zabbix_host_template_list = [
        {"temp_id": "10047", "temp_name": "Zabbix server health"},
        {"temp_id": "10343", "temp_name": "Linux by Zabbix agent active"}
    ]
    default_paas_password = "admin"
    default_zabbix_password = "admin"
    default_zabbix_api_password = "OpsAny@2020"
    default_zabbix_api_username = "zabbixapi"
    default_modify_zabbix_password = "OpsAny@2020"
    start(
        options.domain,
        options.private_ip,
        options.paas_username,
        options.paas_password,
        options.zabbix_ip,
        options.zabbix_password,
        options.zabbix_version,
        options.zabbix_api_password,
        options.modify_zabbix_password,
    )

"""
# 不修改Admin的Zabbix密码可以不传modify_zabbix_password
# 手工重跑（与 ./saas-ce-install.sh zabbix_add 等价）：
python3 ../saas/init-ce-monitor-zabbix.py --domain $DOMAIN_NAME --private_ip $LOCAL_IP \
    --paas_username admin --paas_password $ADMIN_PASSWORD \
    --zabbix_ip $LOCAL_IP --zabbix_password zabbix \
    --zabbix_api_password ${ZABBIX_API_PASSWORD} --modify_zabbix_password ${ZABBIX_ADMIN_PASSWORD} \
    --zabbix_version 8.0
"""

