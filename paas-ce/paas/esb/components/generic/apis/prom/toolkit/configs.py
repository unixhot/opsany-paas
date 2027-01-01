#-*- coding: utf-8 -*-

from esb.utils import SmartHost
import settings

# 系统名的小写形式要与系统包名保持一致
SYSTEM_NAME = 'prom'

host = SmartHost(
    # 需要填入系统正式环境的域名地址
    host_prod=settings.PAAS_DOMAIN,
)

# 🔴 应用监控（prom）已并入监控平台（monitor），这 20 个 ESB 接口现在由 monitor 提供：
#    monitor/urls.py 里把 prom.esb_urls 挂在 api/monitor/esb/v0_1/prom/ 下
#    （用独立 prom/ 前缀，避免和 monitor 自己的 get-info-for-workbench/ 撞车）。
#    组件名/vsys_name 仍叫 prom，调用方（工作台、应用平台、DevOps）不用改。
base_api_url = "/{}/monitor/api/monitor/esb/v0_1/prom/".format(getattr(settings, "BK_ENV", "o"))
