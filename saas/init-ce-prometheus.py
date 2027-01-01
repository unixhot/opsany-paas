#! /usr/bin/python3
# -*- coding: utf8 -*-


import requests
import json
import sys
import urllib3

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
import argparse


class OpsAnyApi:
    def __init__(self, paas_domain, username, password):
        self.paas_domain = paas_domain
        self.session = requests.Session()
        self.session.headers.update({"referer": paas_domain})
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

    def init_control_prometheus(self, prom_dict):
        try:
            CONTROL_API = "/o/control/api/control/v0_1/controller-prom-init/"
            CONTRO_URL = self.paas_domain + CONTROL_API
            response = self.session.put(url=CONTRO_URL, data=json.dumps(prom_dict), verify=False)
            if response.status_code == 200:
                json_data = response.json()
                if json_data.get("code") != 200:
                    return False, json_data.get("message")
                return True, response.json()
            else:
                res = {"code": 500, "message": "error", "data": response.status_code}
            if res.get("code") == 200:
                return True, res.get("data") or res.get("message")
            else:
                return False, res.get("data") or res.get("errors") or res.get("message")
        except Exception as e:
            return False, str(e)


def start(paas_domain, username, password, prom_dict):
    run_obj = OpsAnyApi(paas_domain=paas_domain, username=username, password=password)
    if not run_obj.status:
        print("[ERROR] Login OpsAny failed, error info: {}".format(str(run_obj.token)))
        return False

    # 1. Initialise the Prometheus related services on the control platform
    status, message = run_obj.init_control_prometheus(prom_dict)
    if status:
        print("[SUCCESS] Init Control Prometheus Success.")
    else:
        print("[ERROR] Init Control Prometheus Error, error info: {}".format(str(message)))
    return status


def add_parameter():
    parameter = argparse.ArgumentParser("init-ee-prometheus")
    parameter.add_argument("--domain", help="domain parameters.", required=True)
    parameter.add_argument("--local_ip", help="local_ip prometheus consul alertmanager server ip.", required=True)
    parameter.add_argument("--username", help="opsany admin username.", required=True)
    parameter.add_argument("--password", help="opsany admin password.", required=True)
    parameter.add_argument("--prom_username", help="Prometheus username.", required=True)
    parameter.add_argument("--prom_password", help="Prometheus password.", required=True)
    parameter.add_argument("--consul_token", help="Consul token.", required=True)
    parameter.add_argument("--alertmanager_username", help="Alertmanager username.", required=True)
    parameter.add_argument("--alertmanager_password", help="Alertmanager Password.", required=True)
    parameter.parse_args()
    return parameter


if __name__ == "__main__":
    parameter = add_parameter()
    options = parameter.parse_args()
    domain = options.domain  # domain name
    local_ip = options.local_ip  # internal IP
    username = options.username  # platform username
    password = options.password  # platform password
    prom_username = options.prom_username  # Prometheus username
    prom_password = options.prom_password  # Prometheus password
    consul_token = options.consul_token  # Consul token
    alertmanager_username = options.alertmanager_username  # Alertmanager username
    alertmanager_password = options.alertmanager_password  # Alertmanager password

    prom_dict = {
        "name": "内置Prometheus",
        "description": "",
        "data_type": "init",
        "default": True,
        "prom_url": f"http://{local_ip}:9090",
        "prom_username": prom_username,
        "prom_password": prom_password,
        "consul_url": f"http://{local_ip}:8500",
        "consul_password": consul_token,
        "alertmanager_url": f"http://{local_ip}:9093",
        "alertmanager_username": alertmanager_username,
        "alertmanager_password": alertmanager_password,
        "basic_auth": True,
        "consul_basic_auth": True,
        "alertmanager_basic_auth": True,
    }

    # 注册失败必须让调用方（prom-install.sh / saas-ce-install.sh）能看出来：
    # 退出码非 0 才会被 shell 判成失败，否则日志里只有一行 [ERROR]、安装照常继续，
    # 用户最后看到的就是「Prometheus 未注册」。
    ok = start(f"https://{domain}", username, password, prom_dict=prom_dict)
    sys.exit(0 if ok else 1)

"""
1. Before running this script, deploy OpsAny CE together with Prometheus, Consul and Alertmanager.
2. Make sure the control platform is healthy and reachable.

python3 init-ee-prometheus.py --domain 192.168.56.11 --local_ip 10.0.0.73 --username admin --password 123456 --prom_username  admin --prom_password OpsAny@2024  --consul_token OpsAny@2024 --alertmanager_username admin --alertmanager_password OpsAny@2024
"""
