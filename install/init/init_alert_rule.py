import os

import requests
import json
import urllib3

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
import argparse

default_notify_policy = {
    "name": "默认通知策略",
    "prom": 1,
    "condition": [{
        "conditionList": [{
            "key": "severity",
            "operator": "3",
            "value": ["Warning", "Average", "High", "Disaster"]
        }]
    }],
    "group_by_type": "1",
    "group_by": [],
    "group_interval": "1",
    "group_interval_type": "1",
    "notify_time_type": "1",
    "custom_weeks_time_dict": {
        "weeks": []
    },
    "notify_frequency": "10",
    "notify_frequency_type": "1",
    "notify_resolved": "1",
    "inform_type_dict": [],
    "need_repeat_notice": "2",
    "need_upgrade_strategy": "1",
    "notify_policy_upgrade": None,
    "enabled": True,
    "notify_object_list": [{
        "type": "1",
        "target_value": "admin",
        "checked_message_type": ["1", "2", "3", "4", "5"],
        "is_activate": True
    }]
}


class OpsAnyApi:
    def __init__(self, paas_domain, username, password, env="prod"):
        self.paas_domain = paas_domain
        self.session = requests.Session()
        self.session.headers.update({'referer': paas_domain})
        self.session.verify = False
        self.username = username
        self.password = password
        self.run_env = "o" if env == "prod" else "t"
        self.login_url = self.paas_domain + "/login/api/v3/login/"
        self.status, self.token, self.csrfmiddlewaretoken = self.login()
        # 社区版 4.0 把「应用监控(prom)」并入了 monitor，接口挂在
        # /{o}/monitor/api/monitor/v0_1/prom/ 下；企业版 prom 仍是独立 SaaS，
        # 路径为 /{o}/prom//api/prom/v0_1/。这里按实际可达性自动选择，两边共用本脚本。
        self.api_prefix = self.detect_api_prefix()
        self.init_alert_rule_url = self.api_prefix + "init-alert-rule/"
        self.init_notify_policy_url = self.api_prefix + "init-notify-policy/"

    def api_prefix_candidates(self):
        return [
            "/{}/monitor/api/monitor/v0_1/prom/".format(self.run_env),
            "/{}/prom//api/prom/v0_1/".format(self.run_env),
        ]

    def detect_api_prefix(self):
        for prefix in self.api_prefix_candidates():
            url = self.paas_domain + prefix + "get-prom-tree/"
            try:
                resp = self.session.get(url, verify=False, timeout=15)
                if (resp.text or "").lstrip().startswith("{"):
                    return prefix
            except Exception:
                continue
        # 都探测不到（比如登录失败）时按社区版路径继续，让后续调用打印明确的错误
        return self.api_prefix_candidates()[0]

    def sync_prom(self):
        """把「管控平台 - 数据接入」维护的 Prometheus 实例同步到 prom 自己的实例表。

        新装环境 prom_controller_prom 是空表（实例原本由独立 prom SaaS 自己建），
        不同步的话初始化会报「Prometheus Server不存在」。接口本身幂等，可重复调用。
        """
        url = self.paas_domain + self.api_prefix + "get-prom-tree/"
        try:
            self.session.get(url, verify=False, timeout=60)
            return True
        except Exception as e:
            print("Sync prometheus instance failed: {}".format(str(e)))
            return False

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


    def init_alert_rule(self, prom, name, yml_str):
        api = self.paas_domain + self.init_alert_rule_url
        try:
            data = {
                "prom": prom,
                "yml_str": yml_str
            }
            res = self.session.post(api, data=json.dumps(data), verify=False)
            try:
                res_data = res.json()
            except Exception as e:
                raise Exception(res.content.decode())
            if res.status_code == 200:
                if res_data.get("code") == 200:
                    return True, res_data.get("message")
            raise Exception(res_data.get("message"))
        except Exception as e:
            return False, "初始化应用监控告警规则失败: {}, {}".format(name, str(e))

    def init_notify_policy(self, data):
        name = data.get("name")
        api = self.paas_domain + self.init_notify_policy_url
        try:
            res = self.session.post(api, data=json.dumps(data), verify=False)
            try:
                res_data = res.json()
            except Exception as e:
                raise Exception(res.content.decode())
            if res.status_code == 200:
                if res_data.get("code") == 200:
                    return True, res_data.get("message")
            raise Exception(res_data.get("message"))
        except Exception as e:
            return False, "初始化应用监控通知规则失败: {}, {}".format(name, str(e))

    def get_alert_rule_list(self, target_path, file_type=".yml"):
        try:
            target_file_dict = {}
            if target_path:
                files = os.listdir(target_path)
                for file in files:
                    if file.lower().endswith(file_type):
                        full_path = os.path.join(target_path, file)
                        with open(full_path, "r", encoding="utf-8") as f:
                            target_file_dict[full_path] = f.read()
            if target_file_dict:
                print("Find Rule: {}, total: {} files, the import will be performed.".format(
                    ", ".join(list(target_file_dict.keys())), len(target_file_dict)))
                return target_file_dict
            else:
                print("Not find valid file in {}, please check the directory.".format(target_path))
                return {}
                # sys.exit(0)
        except Exception as e:
            print("Get target file error, error info: {}".format(str(e)))
            # sys.exit(1)
            return {}


def resolve_target_path(target_path):
    """解析告警规则目录。

    安装脚本在不同目录下调起本脚本（cd /opt/opsany 或 cd /opt/opsany/init），
    相对路径容易落空，这里按常见位置依次尝试，命中即用。
    """
    script_dir = os.path.dirname(os.path.abspath(__file__))
    cwd = os.getcwd()
    candidates = [
        target_path,
        os.path.join(cwd, "init", "alert-rules"),
        os.path.join(cwd, "alert-rules"),
        os.path.join(script_dir, "alert-rules"),
        os.path.join(os.path.dirname(script_dir), "init", "alert-rules"),
    ]
    for path in candidates:
        if path and os.path.isdir(path):
            return os.path.abspath(path)
    return target_path


def run(domain, paas_username, paas_password, prom_name, notify_name, target_path="./alert-rules", env="prod"):
    api = OpsAnyApi(domain, paas_username, paas_password, env=env)
    if not api.status:
        print("初始化应用监控失败: 登录 OpsAny 失败, {}".format(api.token))
        return

    # 先把「数据接入」里的 Prometheus 实例同步到 prom 实例表，否则后面会报
    # 「Prometheus Server不存在」（新装环境该表是空的）
    api.sync_prom()

    # 初始化应用监控告警规则
    alert_yml_dict = api.get_alert_rule_list(resolve_target_path(target_path))
    success, error = 0, 0
    error_message = ""
    for k, v in alert_yml_dict.items():
        status, message = api.init_alert_rule(prom_name, k, v)
        if status: success += 1
        else:
            error += 1
            error_message += f"{k}: {message}\n"
    print(f"初始化应用监控告警规则结束: 成功: {success} 个规则组!, 失败: {error} 个规则组!")
    if error: print(error_message)

    # 初始化应用监控通知规则
    data = default_notify_policy
    data["prom"] = prom_name
    data["name"] = notify_name
    status, message = api.init_notify_policy(data)
    print(f"初始化应用监控通知规则 {f'成功: {notify_name}' if status else f'失败: {message}'}!")


def add_parameter():
    parameter = argparse.ArgumentParser()
    parameter.add_argument("--domain", help="Required parameters.", required=True)
    parameter.add_argument("--paas_username", help="OpsAny Username.", required=True)
    parameter.add_argument("--paas_password", help="OpsAny Password.", required=True)
    parameter.parse_args()
    return parameter


if __name__ == "__main__":
    parameter = add_parameter()
    options = parameter.parse_args()
    prom_name = "内置Prometheus"  # 管控平台-采控管理-Prometheus实例名称
    notify_name = "默认通知策略"  # 应用监控-通知规则-名称
    rules_path = "init/alert-rules"
    run(options.domain, options.paas_username, options.paas_password, prom_name, notify_name, target_path=rules_path, env="prod")
    # 初始化 告警规则和通知规则
    # python init_alert_rule.py  --domain https://DOMAIN --paas_username admin --paas_password 123456
