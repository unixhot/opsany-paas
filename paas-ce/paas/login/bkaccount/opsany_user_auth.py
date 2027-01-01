# -*- coding: utf-8 -*-
import requests
import settings
import json

from requests.packages.urllib3.exceptions import InsecureRequestWarning
requests.packages.urllib3.disable_warnings(InsecureRequestWarning)


# 登录页语言 cookie（opsany_language）的取值归一化。
# 前端写的是 key（chinese_simplified / chinese_traditional / english），
# 但历史数据或人工改过的可能是 zh-CN / en 这类写法，统一映射后再透传给 rbac。
# 键统一是「小写 + 下划线转连字符」后的形式。
LANGUAGE_BY_KEY = {
    "chinese-simplified": "chinese_simplified",
    "zh-cn": "chinese_simplified",
    "zh-hans": "chinese_simplified",
    "chs": "chinese_simplified",
    "chinese-traditional": "chinese_traditional",
    "zh-tw": "chinese_traditional",
    "zh-hant": "chinese_traditional",
    "cht": "chinese_traditional",
    "english": "english",
    "en": "english",
    "en-us": "english",
}


def normalize_login_language(raw):
    """把 cookie 里的语言值归一化成 rbac 认识的三种之一；识别不了返回空串。"""
    if not raw:
        return ""
    key = str(raw).strip().strip('"').strip("'").lower().replace("_", "-")
    return LANGUAGE_BY_KEY.get(key, "")


class OpsAnyRbacUserAuth(object):
    APP_CODE = "rbac"
    APP_SECRET = settings.RBAC_APP_SECRET
    BK_URL = "{}://{}".format(settings.HTTP_SCHEMA, settings.PAAS_INNER_DOMAIN)
    # ACCESS_TOKEN = "opsany-esb-auth-token-9e8083137204"
    ACCESS_TOKEN = None

    def __init__(self, username="", password="", code="", app_id="", domain="", ad_domain="", sso_code="", sso_sign="", auth_type="", params=None):
        self.username = username
        self.password = password
        self.code = code
        self.app_id = app_id
        self.domain = domain
        self.ad_domain = ad_domain
        self.sso_code = sso_code
        self.sso_sign = sso_sign
        self.auth_type = auth_type
        self.params = params

    def check_users(self):
        API = "/api/c/compapi/rbac/user_auth/"
        url = self.BK_URL + API
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            # "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": "admin",
            "username": self.username,
            "password": self.password,
            "code": self.code,
            "appid": self.app_id,
            "domain": self.domain,
            "ad_domain": self.ad_domain,
            "sso_code": self.sso_code,
            "sso_sign": self.sso_sign,
            "auth_type": self.auth_type,
            "params": self.params,
        }
        try:
            res = requests.post(url, json=req, headers={"Cookie": "bk_token=None"}, timeout=10, verify=False)
        except Exception as e:
            return False, {"message": "Auth Error."}
        try:
            data = res.json().get("data")
        except Exception as e:
            return False, {"message": "Link Error."}
        if data:
            return data.get("auth_status"), data
        return False, {"message": "Auth Error."}

    def get_user_google_auth_status(self):
        API = "/api/c/compapi/rbac/get_user_google_auth_status/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": self.username,
            "username": self.username,
            "auth_type": "login"
        }
        url = self.BK_URL + API
        try:
            response = requests.get(url, params=req, headers={"Cookie": "bk_token=None"}, timeout=5, verify=False)
        except Exception as e:
            return "6"
        try:
            end_data = json.loads(response.text)
        except Exception as e:
            return "6"
        if end_data.get("result"):
            end_data = end_data.get("data")
            return end_data
        return "6"
    
    def get_rbac_auth_config(self, username):
        API = "/api/c/compapi/rbac/get_user_rbac_auth_config/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": "admin",
            "username": username,
            "data_type": "mfa_days,verification_code_config,password_retry_times_config"
        }
        url = self.BK_URL + API
        try:
            response = requests.get(url, params=req, headers={"Cookie": "bk_token=None"}, timeout=5, verify=False)
        except Exception as e:
            return {}
        try:
            end_data = response.json()
        except Exception as e:
            return {}
        if end_data.get("result"):
            end_data = end_data.get("data")
            return end_data
        return {}

    def update_login_log(self, bk_token, address, user_agent, host_name, data=None):
        API = "/api/c/compapi/rbac/post_login_log/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "token": bk_token,
            "bk_username": self.username,
            "username": self.username,
            "address": address,
            "user_agent": user_agent,
            "host_name": host_name,
            "data": data if not data else {}
        }
        url = self.BK_URL + API
        try:
            response = requests.get(url, params=req, headers={"Cookie": "bk_token={}".format(bk_token)}, timeout=5, verify=False)
        except Exception as e:
            return "Failed"
        try:
            end_data = json.loads(response.text)
        except Exception as e:
            return "Failed" 
        if end_data.get("result"):
            end_data = end_data.get("data")
            return end_data
        return "Failed"
    
    def get_google_auth(self):
        API = "/api/c/compapi/workbench/get_google_auth/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": self.username,
            "username": self.username
        }
        URL = self.BK_URL + API
        response = requests.get(url=URL, params=req, headers={"Cookie": "bk_token=None"}, verify=False)
        try:
            end_data = json.loads(response.text)
        except Exception as e:
            return {}
        dt = {}
        if end_data.get("result"):
            end_data = end_data.get("data", {})
            return end_data
        return dt

    def bind_google_auth(self, secret, verify_code):
        API = "/api/c/compapi/workbench/bind_google_auth/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": self.username,
            "username": self.username,
            "operator": self.username,
            "secret": secret,
            "verify_code": verify_code
        }
        url = self.BK_URL + API
        response = requests.post(url, data=req, headers={"Cookie": "bk_token=None"}, verify=False)
        end_data = json.loads(response.text)
        return end_data

    def check_google_verify_code(self, verify_code, seven_days_free=0):
        API = "/api/c/compapi/rbac/check_google_verify_code/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": self.username,
            "username": self.username,
            "verify_code": verify_code,
            "seven_days_free": seven_days_free,
            "auth_type": "login"
        }
        url = self.BK_URL + API
        try:
            response = requests.post(url, data=req, headers={"Cookie": "bk_token=None"}, timeout=5, verify=False)
        except Exception as e:
            return False
        end_data = json.loads(response.text)
        if end_data.get("result"):
            end_data = end_data.get("data")
            return end_data
        return False

    def get_vx_work_config(self, domain=""):
        API = "/api/c/compapi/rbac/get_wx_work_config/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": "admin",
            "domain": domain
        }
        url = self.BK_URL + API
        try:
            response = requests.post(url, data=json.dumps(req), headers={"Cookie": "bk_token=None"}, verify=False)
            end_data = json.loads(response.text)
        except Exception as e:
           return False, "Failed"
        if end_data.get("result"):
            end_data = end_data.get("data")
            return True, end_data
        return False, end_data.get("message")

    def get_auth_config(self, auth_type="", domain="", language=""):
        """获取登录页配置。

        🔴 语言必须透传到 rbac：这条 ESB 调用的 Cookie 被写死成 bk_token=None，
         rbac 侧读不到 opsany_language，只能按简中返回 —— 表现为「登录页切了 English，
         「欢迎登录智能运维平台」「本地登录」「企业微信」仍是中文」。

        🔴 走 Cookie 而不是请求体：ESB 组件
         components/generic/apis/rbac/get_auth_config.py 的 Form 只白名单了
         auth_type / domain / username，请求体里多传的 language 会被 Form 丢掉，
         而组件是 `cookies=self.request.wsgi_request.COOKIES` 原样转发 Cookie 的
         —— 只有 cookie 这条路一定能到 rbac 的 request.COOKIES。
        """
        API = "/api/c/compapi/rbac/get_auth_config/"
        req = {
            "bk_app_code": self.APP_CODE,
            "bk_app_secret": self.APP_SECRET,
            "bk_access_token": self.ACCESS_TOKEN,
            "bk_username": "admin",
            "auth_type": auth_type,
            "domain": domain,
            "language": language
        }
        cookie = "bk_token=None"
        if language:
            cookie += "; opsany_language=%s" % language
        url = self.BK_URL + API
        try:
            response = requests.post(url, data=json.dumps(req), headers={"Cookie": cookie}, timeout=5, verify=False)
        except Exception as e:
            return False, str(e)
        try:
            end_data = json.loads(response.text)
        except Exception as e:
            return False, []
        if end_data.get("result"):
            end_data = end_data.get("data")
            return True, end_data
        return False, end_data.get("message")


if __name__ == '__main__':
    # api = OpsAnyRbacUserAuth("huxingqi").get_vx_work_config()
    # print(OpsAnyRbacUserAuth("huxingqi").get_auth_config("white_list"))
    pass
