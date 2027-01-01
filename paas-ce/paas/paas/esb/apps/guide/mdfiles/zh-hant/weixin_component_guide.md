# 微信消息組件
> <font style="font-size:14px;">藍鯨微信消息可通過微信公眾號或者企業微信2種方式進行通知,
> 在配置前請先閱讀2種方式的差異性，再選擇其中一種方式進行配置</font>

| <div style="width:80px">通知方式</div> | 用戶綁定 | open_paas模塊所在伺服器配置 | <div style="width:120px">微信公眾平臺配置</div> |
| --- | --- | --- | --- |
| 微信公眾號 | 用戶客戶端需要有外網或者至少能訪問微信相關鏈接 | (1)必須要有外網或者能訪問微信提供的API<br>(2)需要反向代理，能夠讓代理轉發到http://\{paas_domain\}/console/user_center/weixin/mp/callback/| (1)伺服器配置<br>(2)消息模板配置 |
| 企業微信 | 用戶客戶端需要有外網或者至少能訪問微信相關鏈接 | 必須要有外網或者能訪問微信提供的API | 授權回調域配置 |

### 前提準備
* open_paas模塊所在伺服器必須能訪問微信提供的API，微信相關域名如下

```bash
# 微信提供的API 協議均為https
# 微信公眾號
api.weixin.qq.com
# 企業微信
qyapi.weixin.qq.com
```

* 確保用戶客戶端瀏覽器能夠訪問微信相關鏈接，微信相關域名如下

```bash
# 微信提供的API 協議均為https
# 微信公眾號
mp.weixin.qq.com
# 企業微信
open.work.weixin.qq.com
rescdn.qqmail.com
js.aq.qq.com
```

### 入口說明
* 微信公眾號： https://mp.weixin.qq.com/
* 企業微信：https://work.weixin.qq.com/
* 藍鯨微信組件配置入口：http://{paas_domain}/esb/manager/index/, 通道管理 → 找到通道名稱為“發送微信消息”的組件 → 組件配置
* 藍鯨用戶微信綁定入口： http://{paas_domain}, 個人中心 → 微信綁定

### 一. 微信公眾號
#### 微信公眾號 → 消息模板配置
> <font style="font-size:14px;">請進入微信公眾平臺“公眾號後台 → 模板消息 → 模板庫”</font>

* 搜索“藍鯨消息提醒”，只有所在行業是IT科技 互聯網才能搜索到，其他行業可以請自行添加模板，點擊幫助我們完善模板，進入模板庫添加（提交後需要一定時間的審核）
![](/static/esb/guide/weixin_component_guide/15081375626539.jpg)

![](/static/esb/guide/weixin_component_guide/15081379473152.jpg)

* 藍鯨默認模板內容和藍鯨組件參數與模版參數映射關係如下圖所示，如需調整，可修改 open_paas/esb/components/generic/apis/cmsi/send_weixin.py 中的 get_mp_msg_data 方法

  ![](/static/esb/guide/weixin_component_guide/15081384579344.jpg)

   | 組件參數 | 微信消息模板參數 |
   | --- | --- |
   | heading | first |
   | message | Keyworkd1 |
   | date | keyworkd2 |
   | remark | Remark |

* 若已經添加模塊庫或者已經搜索到“藍鯨消息通知”的模板庫，點擊詳情進入該模板並添加該模板，添加後在“功能 → 模板消息 → 我的模板”中將看到添加的消息模板，其中的模版ID是我們後續配置組件需要的

#### 微信公眾號 → IP白名單和伺服器配置
> <font style="font-size:14px;">請先在微信公眾平臺上查看公眾號後台 → 開發 → 基本配置，是否已經配置了伺服器配置（伺服器地址，令牌，消息加解密密鑰，消息加解密方式）![](/static/esb/guide/weixin_component_guide/15081252708641.jpg)</font>

##### 1. 基本配置 → IP白名單
由於ESB發送微信消息需要調用微信獲取AccessToken接口，所以需要在“基本配置 → 公眾號開發者信息 → IP白名單”中配置藍鯨PaaS部署的機器IP

##### 2. 微信公眾平臺上已配置了伺服器配置
聯繫配置了伺服器配置的人員，請其協助將在伺服器地址響應的服務中添加調用http://{paas_domain}/console/user_center/weixin/mp/callback/（透傳微信事件推送） （<font style="color:red">非80端口則paas_domain需帶上端口，若是ssl，則需將http改為https</font>）

##### 3. 微信公眾平臺上未配置伺服器配置
填寫伺服器配置（填寫完，<font style="color:red">先不要點擊提交</font>）

* url 填寫外網能夠訪問到的URL（暫時稱為weixin_server_url）
同時需要配置反向代理，將weixin_server_url 轉發到企業藍鯨平臺http://{paas_domain}/console/user_center/weixin/mp/callback/ （<font style="color:red">非80端口則paas_domain需帶上端口，若是ssl，則需將http改為https</font>）
* Token 英文或數字，長度為3-32字符，請自行定義隨機填寫
* EncodingAESKey 點擊隨機生成即可
* 消息加解密方式，選擇明文模式即可（任何一種模式都不影響）

填寫完伺服器配置後，請<font style="color:red">不要點擊提交</font>，其實提交也沒用，一定會出現“Token驗證失敗”，因為點擊提交，微信會驗證weixin_server_url能夠正常響應驗證，由於還未配置藍鯨微信消息通知組件，所以一定是失敗的，故需要先進行下一步“配置完藍鯨微信消息通知組件”,再返回來點擊提交（<font style="color:red">記得下一步完成後回來點擊提交!!!</font>）


#### 藍鯨平臺 → API網關
> <font style="font-size:14px;">藍鯨微信組件配置入口：http:/{paas_domain}/esb/manager/index/, 通道管理 → 找到通道名稱為“發送微信消息”的組件 → 組件配置
![](/static/esb/guide/weixin_component_guide/15081404321746.jpg)</font>

* wx_type 選擇“微信公眾號”
* wx_app_id 【“微信公眾號 → 開發 → 基本配置 → 公眾號開發信息”】開發者ID(AppID)
* wx_secret 【"微信公眾號 → 開發 → 基本配置 → 公眾號開發信息"】開發者密碼(AppSecret)
  由於沒有顯示，可以請企業內維護該公眾號的管理員提供
* wx_token 【"微信公眾號 → 開發 → 基本配置 → 伺服器配置"】令牌(Token)
* wx_template_id【“微信公眾號 → 功能 → 模板消息”】選擇之前第一步中配置的消息模板的模板ID

至此藍鯨通過公眾號發送消息的配置完成，請到最後一步用戶綁定後驗證配置是否正確

### 二. 企業微信
#### 企業微信配置
* 配置用於藍鯨消息通知的應用

“企業微信 → 企業應用” 可以選擇已經存在的自建應用或者新建一個應用，將應用的可見範圍設置為全企業人員（或至少設置為可能需要接送微信消息通知的人員）

* 配置Web網頁登錄授權回調域

“企業微信 → 企業應用 → 選擇對應的應用 → 企業微信授權登錄 → 設置 → Web網頁
 → 設置授權回調域” 設置{paas_domain}為登錄授權回調域 （<font style="color:red">非80端口則paas_domain需帶上端口</font>）

#### 藍鯨平臺 → API網關
> <font style="font-size:14px;">藍鯨微信組件配置入口：http:/{paas_domain}/esb/manager/index/, 通道管理 → 找到通道名稱為“發送微信消息”的組件 → 組件配置
![](/static/esb/guide/weixin_component_guide/15081438048577.jpg)</font>

* wx_type 選擇"企業微信"
* wx_qy_corpid 【"企業微信 → 我的企業 → 企業信息"】CorpID
* wx_qy_corpsecret【“企業微信 → 企業應用 → 選擇對應應用”】Secret
* wx_qy_agentid【“企業微信 → 企業應用 → 選擇對應應用”】AgentId

至此藍鯨通過企業微信發送消息的配置完成，請到最後一步用戶綁定後驗證配置是否正確

### 用戶綁定
> <font style="font-size:14px;">藍鯨桌面 → 個人中心 → 綁定微信</font>

點擊"綁定微信"，掃描綁定即可
需要注意：

（1）若是企業微信，需要用戶用企業微信APP進行掃描

### 其它注意項
* **組件會根據開發者ID和開發者密碼，獲取access_token發送模版消息等，業務若需集中管理 access_token，可優化 components/apis/weixin_mp/get_token.py 中 access_token 獲取邏輯**
* 用戶綁定二維碼未出現原因

（1）用戶客戶端未能訪問外網或無法訪問微信相關URL

（2）open_paas所在伺服器服務訪問外網或至少無法請求微信相關接口
