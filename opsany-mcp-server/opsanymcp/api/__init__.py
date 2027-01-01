from opsanymcp.api.base_api import BaseObj
from opsanymcp.api.cmdb_api import CMDBApi
from opsanymcp.api.control_api import ControlApi
from opsanymcp.api.job_api import JobApi
from opsanymcp.api.rbac_api import RbacApi
from opsanymcp.api.monitor_api import MonitorApi
from opsanymcp.api.workbench_api import WorkbenchApi
from opsanymcp.api.event_api import EventApi
from opsanymcp.api.prom_api import PromApi
from opsanymcp.api.kbase_api import KbaseApi


__all__ = ["BaseObj", "CMDBApi", "RbacApi", "MonitorApi", "WorkbenchApi", "JobApi", "ControlApi",
           "EventApi", "PromApi", "KbaseApi"]


API_CLASS_DICT = {
    "opsany_cmdb": CMDBApi,
    "opsany_rbac": RbacApi,
    "opsany_monitor": MonitorApi,
    "opsany_workbench": WorkbenchApi,
    "opsany_job": JobApi,
    "opsany_control": ControlApi,
    "opsany_event": EventApi,
    "opsany_prom": PromApi,
    "opsany_kbase": KbaseApi,
}

_SORTED_PREFIXES = sorted(API_CLASS_DICT.keys(), key=len, reverse=True)


def get_opsany_api(name, config, username, api_token):

    api_class = BaseObj
    for prefix in _SORTED_PREFIXES:
        if name.startswith(prefix):
            api_class = API_CLASS_DICT[prefix]
            break
    api = api_class(name, config, username, api_token)
    # 检查请求状态
    if not api.request_status:
        return False, api, api.to_json(False, api.request_message)
    return True, api, "Success"


if __name__ == '__main__':
    from opsanymcp import load_yaml_config
    config_status, config = load_yaml_config("../../config/config.yaml")
    print(config_status, config)
    if not config_status:
        pass
    username, user_api_token = "huxingqi", "tO3irgNycyPCFAtBozn0n-fUZLLNFzyqnMO27scxqM7MfEuwVUP3hrequj2oFlHV_s7pDfxPFsiBOPZOlocfDg"

    import time
    t1 = time.time()
    name, arguments = "opsany_cmdb_get_resource", {"model_code": "RACK", "search": "上海A区-机柜01", "limit": 10}

    status, api, msg = get_opsany_api(name, config, username, user_api_token)
    print(777777, api.run(arguments))
    print(666666, status, api, msg)
    print(len("opsany_cmdb_get_resource_link_inst_fields_and_count"))
    t2 = time.time()
    print("耗时：", t2-t1)