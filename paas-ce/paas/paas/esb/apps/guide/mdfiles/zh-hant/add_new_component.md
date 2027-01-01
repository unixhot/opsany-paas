# 組件編碼 / [附錄](#appendix)

組件編碼，通過編寫組件代碼，添加組件通道配置，提供API服務。以如下接口為例，詳細介紹如何開發新組件。

`注：適用於需自定義處理邏輯的場景`

- 系統名稱：主機配置平臺 HCP
- 接口名稱：查詢主機列表 get_host_list
- 接口地址：http://hcp.domain.com/hcp/get_host_list/

## 添加系統

[添加一個新的系統](/esb/manager/system/add/){:target="_blank"}，系統信息中填入以下內容：

- 系統名稱：HCP
- 系統標籤：主機配置平臺

## 創建系統及組件文件
在項目的components/generic/apis/下，按照下面結構創建目錄及文件(模版[下載](/static/esb/guide/hcp.tar.gz))：
```
# 若 apis 不存在，請先創建文件夾 apis，並在其下創建文件 __init__.py
components/generic/apis/
|-- __init__.py
|-- hcp
|   |-- __init__.py
|   |-- toolkit
|   |   |-- __init__.py
|   |   |-- configs.py
|   |   |-- tools.py
|   |-- get_host_list.py

```
- hcp 為系統包，包名為系統名稱小寫
- hcp/toolkit 為系統工具包，存儲系統配置及共用方法
- hcp/toolkit/configs.py 為系統配置模塊，配置系統名稱、系統域名地址等
- hcp/toolkit/tools.py 為系統共用方法模塊
- hcp/get_host_list.py 為"查詢主機列表"組件模塊

## 組件配置中添加系統信息
在"components/generic/apis/hcp/toolkit/configs.py"中添加系統配置，樣例如下：
```python
# -*- coding: utf-8 -*-
from esb.utils import SmartHost


# 系統名的小寫形式要與系統包名保持一致
SYSTEM_NAME = 'HCP'

host = SmartHost(
    # 需要填入系統正式環境的域名地址
    host_prod='hcp.domain.com',
)
```

## 開發組件模塊
在"components/generic/apis/hcp/get_host_list.py"中添加組件代碼，樣例如下：
```python
# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm, TypeCheckField
from components.component import Component
from .toolkit import configs


class GetHostList(Component):
    """
    apiLabel 查詢主機列表
    apiMehtod GET

    ### 功能描述

    查詢主機列表

    ### 請求參數

    {{ common_args_desc }}

    #### 接口參數

    | 字段  |  類型 | 必選   |  描述     |
    |-----------|------------|--------|------------|
    | app_id  |  int    | 是  | 業務ID  |
    | ip_list |  array  | 否  | 主機IP地址，包含 ip 和 bk_cloud_id；其中，bk_cloud_id表示雲區域ID  |

    ### 請求參數示例

    ```python
    {
        "bk_app_code": "esb_test",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "bk_biz_id": 1,
        "ip_list": [
            {
                "ip": "10.0.0.1",
                "bk_cloud_id": 0
            },
            {
                "ip": "10.0.0.2"
                "bk_cloud_id": 0
            }
        ]
    }
    ```

    ### 返回結果示例

    ```python
    {
        "result": true,
        "code": 0,
        "message": "",
        "data": [
            {
                "inner_ip": "10.0.0.1",
                "bk_cloud_id": 0,
                "host_name": "db-1",
                "maintainer": "admin"
            },
            {
                "inner_ip": "10.0.0.2",
                "bk_cloud_id": 0,
                "host_name": "db-2",
                "maintainer": "admin"
            }
        ]
    }
    ```
    """

    # 組件所屬系統的系統名
    sys_name = configs.SYSTEM_NAME

    # Form處理參數校驗
    class Form(BaseComponentForm):
        bk_biz_id = forms.CharField(label=u'業務ID', required=True)
        ip_list = TypeCheckField(label=u'主機IP地址', promise_type=list, required=False)

        # clean方法返回的數據可通過組件的form_data屬性獲取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=['bk_biz_id', 'ip_list'])

    # 組件處理入口
    def handle(self):
        # 獲取Form clean處理後的數據
        data = self.form_data

        # 設置當前操作者
        data['operator'] = self.current_user.username

        # 請求系統接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='/hcp/get_host_list/',
            data=json.dumps(data),
        )

        # 對結果進行解析
        code = response['code']
        if code == 0:
            result = {
                'result': True,
                'data': response['data'],
            }
        else:
            result = {
                'result': False,
                'message': result['message']
            }

        # 設置組件返回結果，payload為組件實際返回結果
        self.response.payload = result
```

注意：

- 組件類名，為組件模塊名去掉下劃線(_)，並轉為駝峰形式，如get_host_list組件類名應為GetHostList
- 組件開頭部分為組件文檔，註冊組件通道後，通過下面指令可更新文檔，[組件文檔地址](/esb/api_docs/system/){:target="_blank"}


```shell
workon esb
python manage.py sync_api_docs
```

## 註冊組件通道
組件模塊開發完成後，[註冊組件通道](/esb/manager/channel/add/){:target="_blank"}，通道信息中填入內容如下：

- 通道名稱：查詢服務列表
- 通道路徑：/hcp/get_host_list/
- 所屬系統：選擇 HCP 系統
- 對應組件代號：generic.hcp.get_host_list

## 重啟服務
組件添加完成後，重啟服務，重啟步驟如下:
```shell
# INSTALL_PATH 表示項目安裝基準目錄

# 重啟指令
workon open_paas
supervisorctl -c $INSTALL_PATH/etc/supervisor-open_paas.conf restart esb
```

新組件的訪問地址為：
```python
http://xxx.domain.com/api/c/compapi/hcp/get_host_list/
```


# <span id="appendix">附錄</span>

開發新組件時，在組件模塊中，可根據組件基類Component或公用模塊獲取一些有用數據，幫助開發。

## Component基類中可用數據

- request: 請求數據，其中常用的屬性參考下文描述
- form_data: 組件模塊中自定義Form clean後的數據
- current_user: 當前用戶，通過其屬性username獲取當前用戶的用戶名
- outgoing.http_client: 請求接口Client，可用其請求其他接口，具體參數參考下面描述

### Component中request的常用屬性

- request_id: 一次請求的唯一ID，一個uuid字符串
- app_code: 當前請求的應用ID
- kwargs: 當前的請求參數，GET請求中的 QueryString 數據 或 POST 請求中 Request Body 數據，已轉換為dict

### Component中outgoing.http_client支持方法

```python
# response_type: json，接口數據是否需要轉換為JSON字典，其他不轉換
# max_retries: 0, 接口請求異常時，重試次數
# request_encoding: 請求接口參數轉碼為此種類型
# response_encoding: 接口返回數據轉碼為此種類型
outgoing.http_client.request(
    method, host, path, params=None, data=None, headers={},
    response_type='json', max_retries=0, response_encoding=None,
    request_encoding=None, verify=False, cert=None,
    timeout=None
)

outgoing.http_client.get # 表示 request('GET', *args, **kwargs)
outgoing.http_client.post # 表示 request('POST', *args, **kwargs)
```

## common.forms模塊中自定義Field

- ListField: 列表Field，可將逗號，分號、換行、空格分隔的字符串，轉換為列表，如可將"123;456;789"轉換為["123", "456", "789"]
- TypeCheckField: 類型檢測Field, 通過設置promise_type參數，檢測數據的類型，若參數類型不符，拋出異常
- DefaultBooleanField: 默認布爾Field，布爾數據可通過default參數設置默認值


## 組件內調用其他組件的方式

- invoke_other方式，當前用戶current_user會傳遞到被調用組件
```python
result = self.invoke_other('generic.auth.get_user', kwargs={'username': 'xxx'})
```

- 直接調用方式
```python
from esb.components.generic.apis.auth.get_user import GetUser
result = GetUser().invoke(kwargs={'username': 'xxx'})
```
