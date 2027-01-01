# -*- coding: utf-8 -*-
"""用户态（bk_token）调用 ESB 通用 API 的收紧策略（安全测试报告 F-10 / F-11 / F-12）。

背景：/api/c/compapi/<sys>/<api>/ 通道同时接受两种身份：
  · 应用凭证：bk_app_code + bk_app_secret
  · 用户登录态：bk_token
用户态只证明「这个人登录过」，不代表他有权读取目标 SaaS 的全量管理数据；而通用 API 多数
只是把调用者的 cookies 原样透传给后端 SaaS，后端按 cookie 里的用户身份放行 —— 于是任何
低权限登录用户都能拿到用户列表 / K8s 集群 / 堡垒机凭证清单 / 主机列表。

策略：下面这些「管理视角全量清单」只允许应用凭证调用，用户态调用直接拒绝。
（SaaS 后端用 EsbApi 调它们时带的是 bk_app_code + bk_app_secret，走应用凭证分支，不受影响。）
若要放开某个接口，把对应代号从集合里删掉即可。
"""
from common.errors import CommonAPIError

# 组件代号，对应 Component.get_name() / ESBChannel.component_codename
USER_TOKEN_FORBIDDEN_CODES = {
    "rbac.get_all_user",
    "rbac.get_all_department_user_tree",
    "k8s.get_k8s_cluster",
    "bastion.get_credential_list",
    "control.get_host_list",
}

# 整个系统维度的组件禁止纯用户态（仅 bk_token，不含 app 凭证）调用：
# control 下包含 post_shell / post_script / get_minion_file / get_host_list /
# get_agent_info_by_group 等执行与全量资产组件，普通用户拿到 bk_token 后不应能经
# ESB 调用它们。带上合法 bk_app_code + bk_app_secret 的内部服务调用不受影响。
USER_TOKEN_FORBIDDEN_PREFIXES = (
    "control.",
)


def _normalize_comp_code(comp_code):
    """ESBChannel.component_codename 实际带 generic. / generic.v2. 前缀，
    策略集合/前缀按不带前缀的组件代号维护，这里统一归一化后再匹配。"""
    code = comp_code or ""
    for prefix in ("generic.v2.", "generic."):
        if code.startswith(prefix):
            code = code[len(prefix):]
            break
    return code


def enforce_user_token_policy(request, comp_code):
    if not getattr(request, "auth_by_user_token", False):
        return
    # 同时携带合法应用凭证的调用是内部 SaaS 调用（如 job -> control），
    # 应用凭证已经由 AppAuthValidator 校验证书；只有「纯用户态」才拦截。
    if getattr(request, "auth_by_app", False):
        return
    code = _normalize_comp_code(comp_code)
    if code in USER_TOKEN_FORBIDDEN_CODES or any(
            code.startswith(prefix) for prefix in USER_TOKEN_FORBIDDEN_PREFIXES):
        raise CommonAPIError(
            "该接口仅允许应用凭证（bk_app_code + bk_app_secret）调用，不支持用户登录态直接访问"
        )
