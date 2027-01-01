# CMSI消息組件

當前，API網關提供的消息通知通道有：

- 公共語音通知: /cmsi/send_voice_msg/
- 發送郵件: /cmsi/send_mail/
- 發送微信: /cmsi/send_weixin/
- 發送短信: /cmsi/send_sms/

API網關定義了這些消息通知組件的[接口協議](/esb/api_docs/system/CMSI/){:target="_blank"}，給出了組件樣例（參考項目下的 components/generic/templates/cmsi/），但是，並沒有完全實現組件內容，用戶可根據接口協議，重寫此部分組件。API網關為降低實現消息通知組件的難度，提供了在線更新組件配置，不需編寫組件代碼的方案。

**注意：**若要更改組件樣例，需將樣例代碼copy到components/generic/apis/cmsi/下修改，components/generic/templates/cmsi中內容，每次發布都會被覆蓋。

## 方案一

用戶提供兼容消息通知組件[接口協議](/esb/api_docs/system/CMSI/){:target="_blank"}的接口，然後，通過以下步驟配置到組件，API網關會將請求轉發到此接口。

1. 在[**通道管理**](/esb/manager/channel/list/){:target="_blank"}中找到對應的組件通道，打開編輯頁面
2. 在**組件配置**下，將接口地址配置到變量 dest_url 下 

**注意：**
```
1. send_voice_msg 組件，若 receiver__username 參數有效，將會根據平臺用戶數據，生成參數 user_list_information
2. send_mail 組件，若 receiver__username，cc__username 參數有效，將會根據平臺用戶數據，分別生成參數 receiver, cc
3. send_sms 組件，若 receiver__username 參數有效，將會根據平臺用戶數據，生成參數 receiver
4. send_mail 組件配置中，變量 mail_sender 表示默認的郵件發送者

```
## 方案二

### 發送郵件

用戶提供 SMTP 郵件服務地址和帳號，然後，通過以下步驟配置到發送郵件組件，支持通過 SMTP 發送郵件。

1. 在[**通道管理**中](/esb/manager/channel/list/){:target="_blank"}查找 /cmsi/send_mail/ 組件通道，打開編輯頁面
2. 在**組件配置**下，將 SMTP 協議信息配置到變量 smtp_host, smtp_port, smtp_user, smtp_pwd 下


### 發送短信

用戶提供騰訊雲應用帳號，然後，通過以下步驟配置到發送短信組件，支持通過騰訊雲發送短信

1. 在[**通道管理**中](/esb/manager/channel/list/){:target="_blank"}查找 /cmsi/send_sms/ 組件通道，打開編輯頁面
2. 在**組件配置**下，將騰訊雲業務帳號配置到變量 qcloud_app_id, qcloud_app_key 下，**騰訊雲帳號為高度敏感信息，注意保密**

**注意：**發送短信前，需要到騰訊雲上，在應用下創建簽名，及創建正文模版

### 發送微信消息

支持發送企業微信消息和微信公眾號消息。用戶提供企業微信帳號或微信公眾號帳號，然後，通過以下步驟配置到發送微信消息組件。

1. 在[**通道管理**中](/esb/manager/channel/list/){:target="_blank"}查找 /cmsi/send_weixin/ 組件通道，打開編輯頁面
2. 在**組件配置**下，通過選擇 wx_type，指定要發送的消息類型：企業微信、微信公眾號，然後，將對應微信帳號的信息配置到相應變量，**微信帳號為高度敏感信息，注意保密**

**注意：**發送微信公眾號消息時，應用需在微信創建消息模版，模版包含4個變量：first(對應組件參數 heading), keyword1(對應組件參數 message), keyword2(對應組件參數 date), remark(對應組件參數 remark)，更多[微信消息組件](/esb/guide/page/weixin_component_guide){:target="_blank"}介紹
