# 自定義配置管理

用戶開發組件或自助接入API時，都需要將配置信息，同步到資料庫中；
通過管理端管理配置的方式，不方便對數據進行遷移，因此，API網關提供一種通過配置文件管理配置的方式。

## 配置文件地址

在配置文件中，管理自定義的系統及API配置

```
[install_path]/open_paas/esb/components/generic/apis/conf.py
```

## 配置文件內容

配置文件 `conf.py` 是一個普通的 python 模塊，其中包含以下變量

- SYSTEM_DOC_CATEGORY: 文檔分類，指定系統在[API文檔](/esb/api_docs/system/){:target="_blank"}中所屬的文檔分類
- SYSTEMS: 系統信息，對應管理端的[系統管理](/esb/manager/system/list/){:target="_blank"}
- CHANNELS: 組件通道信息，對應管理端的[通道管理](/esb/manager/channel/list/){:target="_blank"}
- BUFFET_COMPONENTS: 自助接入API信息，對應管理端的[自助接入](/esb/manager/buffet_comp/list/){:target="_blank"}

#### SYSTEM_DOC_CATEGORY

文檔分類
```python
SYSTEM_DOC_CATEGORY = [
    {
        # 文檔分類標籤
        'label': 'Test-Catg',
        # 展示優先級，範圍 [1, 10000]，數字小的展示在前面
        'priority': 100,
        # 文檔分類下的系統名
        'systems': ['TEST'],
    },
]
```

#### SYSTEMS

系統

```python
SYSTEMS = [
    {
        # 系統名稱
        'name': 'TEST',
        # 系統標籤
        'label': 'My Test',
        # 系統接口負責人
        'interface_admin': 'admin',
        # 執行類超時時長
        'execute_timeout': 30,
        # 查詢類超時時長
        'query_timeout': 30,
        # 備註
        'remark': 'My Test',
    },
]

```

#### CHANNELS

組件通道

```python
CHANNELS = [
    # 通道名稱，所屬系統，API類型通過組件模塊自動獲取

    # 通道路徑
    ('/test/healthz/', {
        # 對應組件代號
        'comp_codename': 'generic.test.healthz',
    }),
]

```

#### BUFFET_COMPONENTS

自助接入API

```python
BUFFET_COMPONENTS = [
    {
        # 註冊配置
        # API名稱
        'name': 'get template list',
        # 所屬系統名稱
        'system_name': 'TEST',
        # 註冊到的請求類型
        'registed_http_method': 'GET',
        # 註冊到的API路徑
        'registed_path': '/test/heartbeat/',
        # API類型，2 是查詢API，1 是執行API
        'type': 2,  
        # 超時時長
        'timeout_time': 10,

        # 請求發出前
        # 請求頭信息
        'extra_headers': {
            'Token': '1234567890',
        },

        # 請求目的地
        # 目標接口地址
        'dest_url': 'http://domain.test.com/test/heartbeat/',
        # 目標接口請求類型
        'dest_http_method': 'POST',
        # 編碼POST參數方式，可選值：json, form
        'favor_post_ctype': 'json', 
    },
]
```

## 同步配置到資料庫

```shell
workon esb
# 默認情況，當部分配置與資料庫中數據不一致時，顯示差別信息；
# --force，配置與資料庫中數據不一致時，強制將配置更新到資料庫
python manage.py sync_system_and_channel_data [--force]
```
