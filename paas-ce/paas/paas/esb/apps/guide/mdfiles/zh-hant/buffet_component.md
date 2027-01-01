# 自助接入

自助接入，開發者不需要編寫代碼，在[自助接入](/esb/manager/buffet_comp/list/){:target="_blank"}進行配置，
即可將自己的接口接入API網關。以如下接口為例，詳細介紹如何完成自助接入。

`注：適用於將HTTP協議、無需特殊處理的接口，直接對接的場景`

- 系統名稱：主機配置平臺 HCP
- 接口名稱：查詢主機列表 get_host_list
- 接口地址：http://hcp.domain.com/hcp/get_host_list/

## 添加系統

[添加一個新的系統](/esb/manager/system/add/){:target="_blank"}，系統信息中填入以下內容：

- 系統名稱：HCP
- 系統標籤：主機配置平臺

## 添加API配置

打開[自助接入](/esb/manager/buffet_comp/apply/){:target="_blank"}頁面，填寫接口配置信息，配置信息包含三部分內容：**註冊配置**、**請求發出前**、**請求目的地**。

#### 註冊配置

註冊配置用於指定用戶訪問API的信息。註冊配置中填入以下內容：

- API名稱：查詢主機列表
- 所屬系統：選擇 HCP 系統
- 註冊到的請求類型：GET
- 註冊到的API路徑：/hcp/get_host_list/

通過"註冊到的路徑"，加上統一前綴，即是API的接口地址：
```
http://xxx.domain.com/api/c/self-service-api/hcp/get_host_list/
```

#### 請求發出前
請求發出前用於配置訪問系統接口時的請求頭信息。

#### 請求目的地
請求目的地用於配置請求系統接口的信息，如系統接口的地址，請求方式，參數設置等。請求目的地配置中填入以下內容：

- 目標接口地址：http://hcp.domain.com/hcp/get_host_list/
- 目標接口請求類型：POST
- 編碼POST參數方式：json `目標接口請求方式為 POST 時，才需要指定`

## API訪問信息
通過上面的配置，即可接入API，訪問API同樣會進行應用和用戶的認證。API的訪問地址為：
```
http://xxx.domain.com/api/c/self-service-api/hcp/get_host_list/
```
