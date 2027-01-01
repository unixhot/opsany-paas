# API調用說明

請求API時，需提供APP應用認證信息和用戶認證信息，用以對APP應用和當前用戶進行認證。

## APP應用認證
使用API前，需先根據[已有應用](/app/list/){:target="_blank"}或[創建一個應用](/app/){:target="_blank"}，獲取應用ID和安全密鑰，作為應用認證信息。

- **應用ID**: 應用唯一標識，創建應用時由創建者指定，可在應用基本信息中通過 **應用 ID** 獲取
- **安全密鑰**: 應用密鑰，創建應用後由平臺生成，可在應用基本信息中通過 **安全密鑰** 獲取

## 用戶認證
用戶認證，通過驗證用戶登錄態實現。用戶登錄態bk_token，在用戶登錄後，存儲在瀏覽器的Cookies中。

調用API時，若無法提供用戶登錄態，可將應用ID添加到**應用免登錄態驗證白名單**中，則此應用請求API時，提供當前用戶的bk_username即可。

- functioncontroller: [通用白名單管理](/admin/bkcore/functioncontroller/){:target="_blank"}，通過指定不同的功能code，維護不同的白名單
- user_auth::skip_user_auth: "應用免登錄態驗證白名單" 功能code，添加此功能code，然後將應用ID添加到"功能測試白名單"中

## API調用

調用API主要有兩種方式，一種是使用APP開發框架中提供的SDK包，一種是根據API地址直接訪問。

### 利用APP開發框架中的SDK包

使用SDK包訪問API有兩種方式，shortcuts或ComponentClient。使用示例如下：

- shortcuts -- get_client_by_request
```python

    from blueking.component.shortcuts import get_client_by_request
    # 默認從django settings中獲取APP認證信息：應用ID和安全密鑰
    # 默認從django request中獲取用戶登錄態bk_token
    client = get_client_by_request(request)
    # 參數
    kwargs = {'bk_biz_id': 1}
    result = client.cc.get_app_host_list(kwargs)
```

- shortcuts -- get_client_by_user
```python
    from blueking.component.shortcuts import get_client_by_user
    # 默認從django settings中獲取APP認證信息：應用ID和安全密鑰
    # 默認從user中獲取username，user為User對象或直接為User中username數據
    user = 'username'
    client = get_client_by_user(user)
    # 參數
    kwargs = {'bk_biz_id': 1}
    result = client.cc.get_app_host_list(kwargs)
```

- ComponentClient
```python
     from blueking.component.client import ComponentClient
     # APP應用ID
     bk_app_code = 'xxx' 
     # APP安全密鑰
     bk_app_secret = 'xxx-xxx-xxx-xxx-xxx' 
     # 用戶登錄態信息
     common_args = {'bk_token': 'xxx'}
     # APP應用ID和APP安全密鑰如未提供，默認從django settings中獲取
     client = ComponentClient(
         bk_app_code=bk_app_code, 
         bk_app_secret=bk_app_secret, 
         common_args=common_args
     )
     # 參數
     kwargs = {'bk_biz_id': 1}
     result = client.cc.get_app_host_list(kwargs)
```

#### APP開發框架中的SDK包

SDK包默認包含系統提供的所有API；

用戶開發的組件及自助接入的API，可以通過以下步驟添加到SDK包：

- 在APP開發框架 blueking/component/apis 目錄下，創建系統包文件，如系統名稱為 agent，可創建系統包文件 agent.py

- 系統包文件中添加API信息，如 agent.py 中添加 create_task 的訪問入口

```python
# -*- coding: utf-8 -*-
from ..base import ComponentAPI


# 系統API集合類的名稱，一般為 Collections + 系統名
class CollectionsAGENT(object):

    def __init__(self, client):
        self.client = client

        # create_task為API名，method為請求API使用的方法，path為API路徑，API域名為系統默認域名
        self.create_task = ComponentAPI(
            client=self.client, method='POST', path='/api/c/compapi/agent/create_task/',
            description=u'',
        )
```

- 在 blueking/component/collections.py 中加入系統API文件信息（若已加入則忽略此步驟）

```python
# 導入路徑
from .apis.agent import CollectionsAGENT 

AVAILABLE_COLLECTIONS = {
    'cc': CollectionsCC,
    'job': CollectionsJOB,
    'bk_login': CollectionsBkLogin,
    
    # 此處加入新包信息
    'agent': CollectionsAGENT,
}
```


### 直接訪問

請求參數包括：應用信息(`bk_app_code + bk_app_secret`)，用戶信息(`bk_token` 或 `bk_username`)，及請求參數

用 curl 直接訪問示例如下：

```powershell
    curl -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_token": "xxx", "bk_biz_id": 1}' 'http://domain.com/path/'

    curl 'http://domain.com/path/?bk_app_code=xxx&bk_app_secret=xxx&bk_token=xxx&bk_biz_id=1'   # 數據需urlencode編碼

```
