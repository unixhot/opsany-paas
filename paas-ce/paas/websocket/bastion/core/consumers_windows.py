import contextlib
import time
import json
import logging
import uuid
import datetime
from django.conf import settings
import threading
import os
from channels.generic.websocket import WebsocketConsumer
from django_redis import get_redis_connection

from bastion.component.redis_client_conn import get_redis_dict_data

try:
    from django.utils.encoding import smart_unicode
except ImportError:
    from django.utils.encoding import smart_str as smart_unicode

from bastion.core.terminal.component import SSHBaseComponent
from bastion.core.status_code import WebSocketStatusCode
from bastion.component.core import CheckUserHostComponent
from bastion.component.common import GetUserInfo
from bastion.models import HostModel, SessionLogModel, HostCredentialRelationshipModel, NetworkProxyModel
from bastion.utils.encryption import PasswordEncryption
from bastion.core.guacamole.component import GuacamoleThread, GuacamoleThreadWrite, setup_session_timer
from bastion.core.guacamole.client import GuacamoleClient

app_logging = logging.getLogger("app")


def resolve_guac_protocol(host=None, cache_data=None):
    """
    根据资源信息决定交给 guacd 的协议名。

    判定顺序（顺序本身有语义，不要随意调换）：
      1. 缓存连接（登录页直接填 IP）：给了 protocol_type 就按它走，没给默认 RDP；
      2. 网络设备：SSH / Telnet 两选一；
      3. 主机：完全按 protocol_type 分派（SSH / RDP / VNC）；
      4. protocol_type 为空的老数据才回落到 system_type（Linux→SSH，其余→RDP）。

    🔴 第 3 步必须是「按协议」而不是「按操作系统」：协议是跨系统的。
       Linux 装 xrdp 就是 RDP，Windows 装 OpenSSH 就是 SSH，Windows 装
       TightVNC/RealVNC 就是 VNC。只按 system_type 判会把这三类全判错，
       表现为前端打开图形工作台、后端却按 SSH 连 guacd（或反之）直接失败。
    """
    if cache_data:
        host_info = cache_data.get("host_info") or {}
        protocol = (host_info.get("protocol_type") or "").strip().upper()
        if protocol in ("VNC", "RDP", "SSH"):
            return protocol.lower()
        # 老前端不传 protocol_type 时保持原有行为
        return "rdp"

    if not host:
        raise Exception("Server not exist!!!")

    if host.resource_type == HostModel.RESOURCE_NETWORK:
        return "ssh" if host.protocol_type == HostModel.PROTOCOL_SSH else "telnet"

    protocol = (host.protocol_type or "").strip().upper()
    if protocol in ("VNC", "RDP", "SSH"):
        return protocol.lower()

    # 兜底：protocol_type 为空（历史数据）才看系统类型
    if (host.system_type or "").strip() == HostModel.SYSTEM_LINUX:
        return "ssh"

    return "rdp"


def build_guac_args(protocol, drive_path=None, recording_path=None, recording_name=None):
    """
    按协议裁剪传给 guacd 的参数。

    RDP 专属参数（security / ignore_cert / 音频 / 磁盘映射）不带给 VNC：
    当前 GuacamoleClient 只按 args 指令里的参数名取值、多余的键会被忽略，
    但 VNC 的真实参数表里没有这些名字，留着纯属噪声；更关键的是
    enable_drive 会触发 guacd 去做 RDP 才有的共享目录挂载。
    """
    args = {}
    if recording_path:
        args.update({
            "recording_path": recording_path,
            "recording_name": recording_name,
            "create_recording_path": "true",
        })
    if protocol == "rdp":
        args.update({
            "security": "any",
            "ignore_cert": "true",
            "disable_audio": "true",
            "enable_drive": "true",
            "create_drive_path": "true",
            "client_name": "OpsAny",
            "drive_name": "Downloads",
            "drive_path": drive_path,
        })
    return args


# 这些键由本服务自己决定，SaaS 侧下发的 guac_options 不允许改写：
#   · hostname/port/username/password 是凭据边界，只在本服务解密与注入；
#   · protocol 走 handshake 的位置参数，不在 args 里；
#   · recording_* 是审计要求，不能被业务配置关掉。
GUAC_OPTIONS_RESERVED_KEYS = (
    "protocol",
    "hostname",
    "port",
    "username",
    "password",
    "recording_path",
    "recording_name",
    "create_recording_path",
)


def merge_guac_options(base_args, guac_options):
    """
    把 SaaS 下发的业务参数（guac_options）合并进 base_args。

    为什么要有这一层：协议与参数以前是硬编码在本文件里的，每加一个 guacd
    参数（remote-app / domain / color-depth…）都得重打 paas 镜像并升级容器，
    发版节奏被卡死。现在 SaaS 侧组装好业务参数随 redis token 下发，
    这里只做校验与合并。

    兼容性：老 token 里没有 guac_options，本函数直接返回 base_args，
    行为与改造前完全一致。
    """
    if not isinstance(guac_options, dict) or not guac_options:
        return base_args

    merged = dict(base_args)
    for key, value in guac_options.items():
        if not isinstance(key, str):
            continue
        # handshake 用 `arg.replace('-', '_')` 去 kwargs 里取值，
        # 所以这里统一收敛成下划线形式，避免同一参数两种写法。
        normalized = key.strip().replace("-", "_")
        if not normalized or normalized in GUAC_OPTIONS_RESERVED_KEYS:
            continue
        if value is None:
            continue
        if isinstance(value, bool):
            merged[normalized] = "true" if value else "false"
        else:
            merged[normalized] = str(value)
    return merged


class GuacamoleWebsocket(WebsocketConsumer):
    GUACD_CLIENT = None
    width = 1920
    height = 1080
    dpi = 900
    wait_time = time.time()
    token = ""
    cache = get_redis_connection("cache")
    user = None
    recording_path = os.path.join(getattr(settings, "GUACD_PATH", "/srv/guacamole"), "logfile")
    recording_name = "UUID"

    def get_request_param_dict(self):
        query_string = self.scope.get("query_string").decode()
        request_param = dict([x.split('=', 1) for x in query_string.split('&')])
        return request_param

    def get_user(self):
        # token = "VdM0Qc5j2JOXCeociGMm9moDoiHblwIF3m1X58rwkzc"
        # user = GetUserInfo().get_user_info(bk_token=token)
        user = GetUserInfo().get_user_info(bk_token=self.scope.get("cookies").get("bk_token"))
        return user

    def get_cookie(self):
        cookie = {}
        cookies = next((header[1].decode() for header in self.scope['headers'] if header[0] == b'cookie'), None)

        if cookies:
            cookie = dict([cookie.split('=', 1) for cookie in cookies.split('&')])
        return cookie

    def get_link_config(self, token):
        try:
            data = get_redis_dict_data(self.cache, token.split("/")[0])
            return True, data
        except Exception as e:
            app_logging.error("[ERROR] SSH web socket, get_link_config error: {}, param: {}".format(
                str(e), str(token))
            )
            return False, {}

    def check_link_user(self, user_id):
        self.user = self.get_user()
        if self.user:
            try:
                if self.user.id == user_id:
                    return True
                return False
            except Exception as e:
                app_logging.error("[ERROR] SSH web socket, check_link_user error: {}, param: {}".format(
                    str(e), str(user_id))
                )
                return False
        return False

    def check_link_time(self, data):
        """
        使用Token从缓存中读取验证数据
        """
        access_data = data.get("access_data")
        try:
            access_ip = self.scope.get("client")[0]
        except Exception as e:
            app_logging.error("[ERROR] SSH web socket, check_link_time error: {}".format(str(e)))
            access_ip = ""
        status, _ = CheckUserHostComponent().check_access_strategy(access_data, access_ip)
        return status

    def check_token(self):
        request_param = self.get_request_param_dict()
        self.token = request_param.get("token")
        if not self.token:
            self.token = self.get_cookie().get("link_token")
        status, data = self.get_link_config(self.token)
        if status:
            status = self.check_link_user(data.get("user_id"))
            if status:
                if data.get("admin") or data.get("cache"):
                    return None, "", data
                status = self.check_link_time(data)
                if status:
                    return True, "", data
                return False, WebSocketStatusCode.ACCESS_ERROR, {}
            return False, WebSocketStatusCode.USER_ERROR, {}
        return False, WebSocketStatusCode.PARAM_ERROR, {}

    def connect(self):  # sourcery skip: raise-specific-error
        self.accept('guacamole')
        self.recording_name = str(uuid.uuid4())
        self.wait_time = time.time()
        status, code, data = self.check_token()
        if not status and status is not None:
            raise Exception(code)
        query_string = self.scope['query_string'].decode()
        if query_string:
            query_dict = dict([x.split('=', 1) for x in query_string.split('&')])
            if query_dict.get("width") and query_dict.get("height") and query_dict.get("dpi"):
                self.width = int(float(query_dict["width"]))
                self.height = int(float(query_dict["height"]))
                self.dpi = int(float(query_dict["dpi"]))
        guacamole_host, guacamole_port = None, None
        try:
            timeout = int(data.get("timeout", 10))
        except Exception:
            timeout = 10
        if data.get("publisher_id"):
            # 应用发布机会话：目标地址与账号都在 token 里，全程不碰主机表
            # （发布机是独立资源类型，没有 HostModel 记录）
            server_ = None
            credential_host = None
            drive_path = None
            ori_drive_path = None
            guacamole_host, guacamole_port = None, None
            network_proxy = None
        elif not data.get("cache"):
            server_ = HostModel.fetch_one(id=data.get("host_id"))
            credential_host = HostCredentialRelationshipModel.fetch_one(id=data.get("credential_host_id"))
            drive_path = os.path.join(getattr(settings, "GUACD_PATH", "/srv/guacamole"), str(server_.id))
            ori_drive_path = os.path.join(getattr(settings, "ORI_GUACD_PATH", "/opt/opsany/uploads/guacamole"), str(server_.id))
            network_proxy = server_.network_proxy
            if network_proxy:
                guacamole_host = network_proxy.windows_ip
                guacamole_port = network_proxy.windows_port
        else:
            server_ = None
            credential_host = None
            drive_path = os.path.join(getattr(settings, "GUACD_PATH", "/srv/guacamole"), str(data.get("host_id")))
            ori_drive_path = os.path.join(getattr(settings, "ORI_GUACD_PATH", "/opt/opsany/uploads/guacamole"), str(data.get("host_id")))
            network_proxy_id = data.get("host_info", {}).get("network_proxy")
            if network_proxy_id:
                try: network_proxy_id = int(network_proxy_id)
                except: raise Exception(WebSocketStatusCode.PROXY_LINK_ERROR)
                network_proxy = NetworkProxyModel.fetch_one(id=network_proxy_id)
                if not network_proxy:
                    raise Exception(WebSocketStatusCode.PROXY_LINK_ERROR)
                guacamole_host = network_proxy.windows_ip
                guacamole_port = network_proxy.windows_port
        if data.get("publisher_id"):
            # 应用发布机会话没有 HostModel（发布机是独立资源表），
            # 协议只能来自 token —— RemoteApp 恒为 rdp（RDP + RAIL 通道）。
            # 不能走 resolve_guac_protocol(server_=None)：它拿不到 host 会
            # 直接抛 "Server not exist!!!"，表现为连接刚建立就被关掉。
            protocol = (data.get("protocol") or "rdp").strip().lower()
        else:
            protocol = resolve_guac_protocol(server_, data if data.get("cache") else None)
        # SaaS 侧显式下发的协议优先：RemoteApp 就是靠这个把会话钉死在 rdp 上
        # （目标主机仍然是 protocol_type=RDP 的 Windows，走 RDP + RAIL 通道）。
        # 只有取到合法协议名才覆盖，避免脏数据把连接打挂。
        token_protocol = (data.get("protocol") or "").strip().lower()
        if token_protocol in ("rdp", "vnc", "ssh", "telnet"):
            protocol = token_protocol

        if (not guacamole_host) and (not guacamole_port):
            # 历史上 VNC 曾走独立的 guacd 1.5.0→1.6.0 过渡实例（GUACD_VNC_HOST/PORT），
            # 现在全平台已统一到 1.6.0 单实例，不再需要单独端口。
            # 🔴 只有显式配了 GUACD_VNC_* 才用独立实例，否则一律回落到主 guacd：
            #    之前这里写死 "4823" 兜底，配置里删掉该键后就指向了一个不存在的端口，
            #    表现为 VNC 登录直接 Connection refused（其它协议正常），很难一眼看出。
            guacamole_host = (getattr(settings, "GUACD_VNC_HOST", None)
                              or getattr(settings, "GUACD_HOST", "127.0.0.1"))
            guacamole_port = (getattr(settings, "GUACD_VNC_PORT", None)
                              or getattr(settings, "GUACD_PORT", "4822"))

        self.GUACD_CLIENT = GuacamoleClient(guacamole_host, guacamole_port, timeout=timeout)
        if server_:
            credential = credential_host.credential
            hostname = server_.host_address.strip()
            port = server_.port
            username = credential.login_name.strip()
            if credential.login_type == credential.LOGIN_AUTO:
                if credential.login_password:
                    password = PasswordEncryption().decrypt(credential.login_password.strip())
                else:
                    password = ""

            else:
                password = data.get("password")
        elif data.get("publisher_id"):
            # 账号在 SaaS 侧已按账号池分配好并写进 token，
            # 这里只负责解密，不需要认识发布机凭证表
            host_info = data.get("host_info") or {}
            account = data.get("credential") or {}
            hostname = (host_info.get("host_address") or "").strip()
            port = int(host_info.get("port") or 3389)
            username = (account.get("login_name") or "").strip()
            if (account.get("login_type") or "auto") == "auto":
                if account.get("login_password"):
                    password = PasswordEncryption().decrypt(account["login_password"].strip())
                else:
                    password = ""
            else:
                password = data.get("password")
        elif data.get("cache"):
            hostname = data.get("host_info").get("ip")
            port = int(data.get("host_info").get("port"))
            username = data.get("host_info").get("username")
            password = data.get("host_info").get("password")
            # app_logging.info(hostname, port, username, password)
        else:
            raise Exception("Server not exist!!!")

        args = build_guac_args(protocol, drive_path,
                               self.recording_path, self.recording_name)
        # SaaS 下发的业务参数（RemoteApp 的 remote_app/remote_app_dir/remote_app_args 等）
        # 在这里合进来；老 token 没有该字段时行为不变。
        args = merge_guac_options(args, data.get("guac_options"))

        # 共享目录只有 RDP 用得上（映射给 Windows 的 Downloads），VNC/SSH 不建。
        # RemoteApp 的 guac_options 会把 enable_drive 置为 false —— 此时不建目录，
        # 因为映射盘在「只有一个应用窗口」的会话里没有入口，建了纯属留垃圾目录。
        drive_enabled = str(args.get("enable_drive", "")).strip().lower() in ("1", "true", "yes")
        if protocol == "rdp" and drive_enabled:
            # 使用 ORI_GUACD_PATH 创建（宿主机实际路径），通过 Docker volume 挂载到
            # GUACD_PATH（容器内路径），guacd 即可读写
            # 注意：guacd 容器内进程可能以非 root 用户运行，因此给 777 权限
            if not os.path.exists(ori_drive_path):
                os.makedirs(ori_drive_path, mode=0o777, exist_ok=True)
            else:
                # 确保已有目录 guacd 也有写入权限
                os.chmod(ori_drive_path, 0o777)
            os.chown(ori_drive_path, 1000, 1000)

        if not os.path.exists(self.recording_path):
            os.makedirs(self.recording_path, exist_ok=True)

        handshake_dict = dict(
            protocol=protocol,
            hostname=hostname,
            port=port,
            username=username,
            password=password,
            width=self.width,
            height=self.height,
            dpi=self.dpi,
            **args
        )
        self.GUACD_CLIENT.handshake(**handshake_dict)
        self.closed = threading.Event()
        guacamolethread = GuacamoleThread(self)
        guacamolethread.daemon = True
        guacamolethread.start()
        self._guacamole_thread = guacamolethread
        guacamolethreadwrite = GuacamoleThreadWrite(self)
        guacamolethreadwrite.daemon = True
        guacamolethreadwrite.start()
        self._guacamole_write_thread = guacamolethreadwrite
        # 会话时长硬超时（token 过期不会打断已建立的图形会话，必须在这里兜住）
        self.start_session_timer(data)
        # 会话日志的系统类型以前恒写 "Windows"：RDP 恰好对，VNC（目标多为 Linux）
        # 会被记错，历史回放也会因此被送进 SSH 文本播放器（画面是空的）。
        if server_:
            session_system_type = server_.system_type or "Windows"
        else:
            session_system_type = (data.get("host_info") or {}).get("system_type") or "Windows"
        save_dict = {
            "user": self.user.username,
            "channel": self.channel_name,
            "resource_type": "host",
            "login_type": 1,
            "system_type": session_system_type,
            "log_name": self.recording_name,
            "guacamole_client_id": self.GUACD_CLIENT.id,
            "width": self.width,
            "height": self.height
        }
        # RemoteApp 会话带上应用标识：审计页要按应用筛选、回放要能定位来源。
        # 普通全桌面会话 token 里没有这两个键，保持 NULL。
        remote_app_id = data.get("remote_app_id")
        if remote_app_id:
            # 发布机会话在日志里标记为应用资源，历史记录里能一眼区分来源
            if data.get("publisher_id"):
                save_dict["resource_type"] = "application"
            try:
                save_dict["remote_app_id"] = int(remote_app_id)
            except (TypeError, ValueError):
                pass
            save_dict["remote_app_name"] = (data.get("remote_app_name") or "")[:128] or None
        if server_:
            save_dict.update({
                "host": server_,
                "host_name": server_.host_name,
                "host_name_code": server_.host_name_code,
                "host_address": server_.host_address,
                "protocol_type": server_.protocol_type,
                "port": server_.port,
                "login_name": credential_host.credential.login_name,
            })
        else:
            host_info = data.get("host_info") or {}
            save_dict.update({
                "host_name": host_info.get("host_name"),
                "host_name_code": host_info.get("host_name_code"),
                "protocol_type": host_info.get("protocol_type") or "RDP",
                "host_address": host_info.get("ip"),
                "port": host_info.get("port"),
                "login_name": host_info.get("username"),

            })
        SessionLogModel.objects.create(**save_dict)

    def disconnect(self, code):
        # 0. 取消会话时长定时器，避免会话正常结束后还留一个定时线程
        if self._session_timer:
            try:
                self._session_timer.cancel()
            except Exception:
                pass
            self._session_timer = None
        # 1. 发送停止信号给两个 Guacamole 线程
        self.closed.set()
        self.closeguacamole()
        # 2. 等待写线程退出（有 1s 超时，最多 2 秒）
        if self._guacamole_write_thread:
            try:
                self._guacamole_write_thread.join(timeout=2)
            except Exception:
                pass
        # 3. 关闭 Guacamole TCP socket → 读线程 recv() 退出
        if self.GUACD_CLIENT and self.GUACD_CLIENT._client is not None:
            try:
                self.GUACD_CLIENT.client.close()
            except Exception:
                pass
        # 4. 等待读线程退出（socket 断开后应快速结束）
        if self._guacamole_thread:
            try:
                self._guacamole_thread.join(timeout=2)
            except Exception:
                pass
        audit_log = SessionLogModel.objects.filter(channel=self.channel_name)
        if audit_log:
            audit_log.update(
                is_finished=True,
                end_time=datetime.datetime.now()
            )
        else:
            app_logging.error(
                "[ERROR] Windows Terminal Not Find Session Log, Channel name: {}".format(self.channel_name))
        with contextlib.suppress(Exception):
            self.close()
        # 断开引用
        self._guacamole_thread = None
        self._guacamole_write_thread = None

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._queue_instance = None
        self.GUACD_CLIENT = None
        self._guacamole_thread = None
        self._guacamole_write_thread = None
        # 会话时长定时器（见 start_session_timer）
        self._session_timer = None

    _queue_instance_class = None

    def queue(self):
        cls = type(self)
        if cls._queue_instance_class is None:
            cls._queue_instance_class = SSHBaseComponent().get_redis_instance()
        return cls._queue_instance_class

    def closeguacamole(self):
        try:
            self.queue().publish(self.channel_name, json.dumps(['close']))
        except Exception:
            pass

    def check_timeout_close(self):
        # 空闲超时退出
        current_time = time.time()
        if int(current_time - self.wait_time) > getattr(settings, "TERMINAL_TIMEOUT", 1800):
            self.send("10.disconnect;")
            self.queue().publish(self.channel_name, "10.disconnect;")
            self.disconnect(1001)

    # ------------------------------------------------------------ 会话时长硬超时
    # 「会话时长 / 连接过期时间」是资源上配置的会话总时长（分钟），SaaS 侧把它连同
    # 签发时间一起写进 token（session_time / start_time）。
    #
    # 🔴 图形通道与 SSH / 数据库通道的差别就在这里：SSH、MySQL、Redis 的 receive
    #    每次收到数据都会重新 check_token，token 一过期（redis ex）下一帧就被踢；
    #    guacamole 通道只在 connect 时校验一次 token，之后 token 过期也不会打断
    #    已建立的会话 —— 只靠 token TTL 的话，用户看到的现象就是「会话时长没生效」。
    #
    # 定时器到点后走与「在线会话 → 下线」完全相同的通道（publish ['close']）：
    # 写线程收到后停掉自己与读线程并关闭 websocket，会话日志在 disconnect 里落 end_time。
    def start_session_timer(self, data):
        self._session_timer = setup_session_timer(self, data)

    def receive(self, text_data=None, bytes_data=None, **kwargs):
        self.check_timeout_close()
        try:
            self.queue().publish(self.channel_name, text_data)
        except Exception as e:
            app_logging.warning("[receive] publish error: %s", e)
        if not text_data.startswith("4.sync,1"):
            self.wait_time = time.time()
        if text_data == '10.disconnect;':
            self.disconnect(1000)
