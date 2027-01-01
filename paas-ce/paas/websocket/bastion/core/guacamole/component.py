# -*- coding: utf-8 -*-
import datetime
import threading
import json
import time
import logging
import ast
import socket
from bastion.core.terminal.component import SSHBaseComponent
try:
    long = int
except NameError:
    long = int
try:
    unicode = str
except NameError:
    unicode = str
from six import string_types as basestring

logger = logging.getLogger("guacamole")


def session_remaining_seconds(data):
    """token 里登记的会话还剩多少秒；None 表示这次会话不限时长

    SaaS 侧签发 token 时写入 session_time（分钟）与 start_time（服务端时间），
    用「到期时刻 - 现在」算剩余秒数，前端与 ws 都不必依赖浏览器时钟。
    """
    try:
        minutes = int(data.get("session_time") or 0)
    except (TypeError, ValueError):
        return None
    if minutes <= 0:
        return None
    elapsed = 0
    start_time = data.get("start_time")
    if start_time:
        try:
            started = datetime.datetime.strptime(str(start_time), "%Y-%m-%d %H:%M:%S")
            elapsed = max(0, int((datetime.datetime.now() - started).total_seconds()))
        except (TypeError, ValueError):
            elapsed = 0
    # 至少给 1 秒：token 已经过期时也要立刻收尾，不能被算成 0 当成「不限时长」
    return max(1, minutes * 60 - elapsed)


def setup_session_timer(consumer, data):
    """给图形会话（RDP / VNC / RemoteApp / 网络设备）起会话时长硬超时

    🔴 为什么图形通道必须自己管时长：SSH / MySQL / Redis 的 receive 每帧都会
       check_token，token 一过期（redis ex 到点）下一帧就被踢；guacamole 通道
       只在 connect 时校验一次 token，之后 token 过期不会打断已建立的会话，
       表现为「资源上配了会话时长，但登录后一直不断」。

    到点后 publish ['close'] 到该会话的 channel —— 与「在线会话 → 下线」同一机制：
    GuacamoleThreadWrite 收到后停掉读写线程并关闭 websocket。
    """
    remaining = session_remaining_seconds(data)
    if not remaining:
        return None

    def _expired():
        logger.info("[session-timer] session time is up, close channel: %s", consumer.channel_name)
        try:
            consumer.queue().publish(consumer.channel_name, json.dumps(['close']))
        except Exception as e:
            logger.warning("[session-timer] close session error: %s", e)

    timer = threading.Timer(remaining, _expired)
    timer.daemon = True
    timer.start()
    logger.info(
        "[session-timer] started, channel: %s, remaining: %ss", consumer.channel_name, remaining
    )
    return timer



class GuacamoleThread(threading.Thread):
    """Thread class with a stop() method. The thread itself has to check
    regularly for the stopped() condition."""

    def __init__(self, websocket):
        super(GuacamoleThread, self).__init__()
        self.websocket = websocket
        self._stop_event = self.websocket.closed
        self.queue = self.redis_queue()
        self.client = self.websocket.GUACD_CLIENT
        self.read_lock = threading.RLock()
        self.write_lock = threading.RLock()

    def stop(self):
        self._stop_event.set()
        self.websocket.disconnect(1000)

    def stopped(self):
        return self._stop_event.is_set()

    def redis_queue(self):
        redis_instance = SSHBaseComponent().get_redis_instance()
        redis_sub = redis_instance.pubsub()
        redis_sub.subscribe(self.websocket.channel_name)
        return redis_sub

    def run(self):
        with self.read_lock:
            try:
                while not self.stopped():
                    try:
                        instruction = self.client.receive()
                    except socket.timeout:
                        # 超时是正常的，重新检查停止标志
                        continue
                    except Exception as e:
                        logger.warning("[GuacamoleThread] receive error: {}".format(str(e)))
                        break
                    if instruction is None:
                        # 连接已断开
                        break
                    if instruction:
                        try:
                            self.websocket.send(instruction)
                        except Exception:
                            break
            finally:
                # 清理 Redis pub/sub
                try:
                    self.queue.unsubscribe()
                    self.queue.close()
                except Exception:
                    pass


class GuacamoleThreadWrite(GuacamoleThread):

    # guacd 的「User is not responding.」判定阈值是 15 秒：只要 15 秒内没收到
    # 客户端（也就是我们这条代理）的任何指令，就直接 5.error + 10.disconnect 断开。
    #
    # 这里的心跳不是锦上添花，是必需：guacd 1.6.0 在画面静止时会大幅减少 sync 下发
    # （实测 15 秒内 1.5.0 发 900+ 条、1.6.0 只发 250~350 条，间隔可达 6~10 秒），
    # 浏览器端没有 sync 可回，链路就进入完全静默，15 秒后必然被踢。
    # 1.5.0 因为 sync 密集、浏览器一直在回、恰好没有暴露这个问题。
    HEARTBEAT_INTERVAL = 5

    def run(self):
        last_active = time.time()
        try:
            while True:
                if self.stopped():
                        break
                # 使用阻塞式消息获取替代忙等轮询（性能优化：减少 CPU 空转）
                text = self.queue.get_message(timeout=1.0)
                now = time.time()
                if text:
                    last_active = now
                    logger.debug('******recv info from redis: %s' % text)
                    try:
                        data = json.loads(text['data'])
                    except (json.JSONDecodeError, TypeError):
                        try:
                            data = ast.literal_eval(text['data'])
                        except (ValueError, SyntaxError, MemoryError):
                            data = text.get('data', text)

                    if data:
                        if isinstance(data, (list, tuple)):
                            if data[0] == 'close':
                                self.stop()
                                continue  # 不继续发送 close 到 guacd
                        if isinstance(data, (long, int)) and data == 1:
                            pass
                        else:
                            with self.write_lock:
                                self.client.send(data)
                # 客户端侧静默超过阈值时补一条 nop 续期，避免被 guacd 判为无响应
                if now - last_active >= self.HEARTBEAT_INTERVAL:
                    try:
                        with self.write_lock:
                            self.client.send('3.nop;')
                            last_active = time.time()
                    except Exception as e:
                        # 连接已断，交给读线程/上层收尾，不要在这里空转刷日志
                        logger.debug('[GuacamoleThreadWrite] heartbeat failed: %r' % e)
                        break
        finally:
            # 清理 Redis pub/sub
            try:
                self.queue.unsubscribe()
                self.queue.close()
            except Exception:
                pass
