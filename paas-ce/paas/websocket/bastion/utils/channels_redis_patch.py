# -*- coding: utf-8 -*-
"""
channels-redis 4.x 对 Redis < 5.0 的兼容性补丁

背景:
    channels-redis 4.0 的 RedisChannelLayer 阻塞接收使用了 BZPOPMIN / ZPOPMIN
    （channels_redis/core.py 的 _brpop_with_clean 和 _clean_receive_backup），
    这两个命令是 Redis 5.0 才加入的。生产环境使用云缓存 Redis 4.0.14，
    WebSocket 终端连接时报错:
        redis.exceptions.ResponseError: unknown command 'BZPOPMIN', ...
    导致 /ws/bastion/terminalchannel/ 等终端通道无法工作。

    云缓存版本固定无法升级 Redis，故在应用启动时 monkey-patch，
    用 Redis 4.0 支持的命令等价实现，随代码发布自动生效。

实现:
    - _brpop_with_clean:
        BZPOPMIN(channel, timeout) -> Lua 脚本原子执行 ZRANGE(0,0,WITHSCORES)+ZREM
        弹出 score 最小成员（与 ZPOPMIN/BZPOPMIN 语义一致），空则短暂 sleep 轮询，
        总超时时间与原版一致（brpop_timeout=5 秒）。
        轮询前的 in-flight 备份队列清理脚本与原版完全相同（EVAL 在 Redis 2.6+ 可用）。
    - _clean_receive_backup:
        ZPOPMIN(backup) -> ZREMRANGEBYRANK(backup, 0, 0)（删除 score 最小成员，无需返回值）

说明:
    - 补丁对 Redis 5.0+ 同样可用（EVAL/轮询在所有版本都支持），
      仅以 ≤50ms 的接收延迟换取版本兼容，对堡垒机终端场景无感知
    - 覆盖 channels_redis.RedisChannelLayer 的所有收发路径，
      WebsocketConsumer / AsyncWebsocketConsumer / 组广播均走这两个方法
"""

import asyncio
import logging

logger = logging.getLogger("app")

_PATCHED_FLAG = "_opsany_zpopmin_compat"

# 轮询间隔（秒）。原版 BZPOPMIN 是服务端阻塞 5 秒，这里改为客户端轮询
POLL_INTERVAL = 0.05

# 原子弹出 score 最小成员，返回结构 {KEYS[1], member, score} 与 BZPOPMIN 一致
# （ZRANGE WITHSCORES 返回的 score 是字符串，浮点精度无损）
_POP_LOWEST_SCRIPT = """
local res = redis.call('ZRANGE', KEYS[1], 0, 0, 'WITHSCORES')
if #res >= 2 then
    redis.call('ZREM', KEYS[1], res[1])
    return {KEYS[1], res[1], res[2]}
end
return nil
"""

# 与原版 _brpop_with_clean 中的清理脚本逐字一致：
# 把上一轮遗留的 in-flight 备份消息按原顺序放回主队列，防止消息丢失
_CLEANUP_SCRIPT = """
    local backed_up = redis.call('ZRANGE', ARGV[2], 0, -1, 'WITHSCORES')
    for i = #backed_up, 1, -2 do
        redis.call('ZADD', ARGV[1], backed_up[i], backed_up[i - 1])
    end
    redis.call('DEL', ARGV[2])
"""


def apply_channels_redis_patch():
    """
    给 channels_redis.RedisChannelLayer 打 Redis < 5.0 兼容补丁。
    幂等，可安全重复调用。返回 True 表示补丁已生效，False 表示 channels_redis 不可用。
    """
    try:
        from channels_redis import core as channels_redis_core
    except ImportError:
        logger.warning("[WARN] channels_redis not installed, skip channels-redis patch")
        return False

    Layer = channels_redis_core.RedisChannelLayer
    if getattr(Layer, _PATCHED_FLAG, False):
        return True

    async def _brpop_with_clean_compat(self, index, channel, timeout):
        """
        Redis < 5.0 兼容版：用 Lua 原子弹出 + 客户端轮询替代 BZPOPMIN。
        消息丢失保护逻辑（备份队列清理与回写）与原版保持一致。
        """
        backup_queue = self._backup_channel_name(channel)
        connection = self.connection(index)
        # 先把上一轮遗留的 in-flight 消息放回主队列（与原版一致）
        await connection.eval(_CLEANUP_SCRIPT, 0, channel, backup_queue)
        # 轮询弹出 score 最小的消息，直到超时
        loop = asyncio.get_running_loop()
        deadline = loop.time() + timeout
        while True:
            result = await connection.eval(_POP_LOWEST_SCRIPT, 1, channel)
            if result is not None:
                # result: [key, member, score]，member 为 bytes，与 BZPOPMIN 返回一致
                member = result[1]
                timestamp = float(result[2])
                await connection.zadd(backup_queue, {member: timestamp})
                return member
            if loop.time() >= deadline:
                return None
            await asyncio.sleep(POLL_INTERVAL)

    async def _clean_receive_backup_compat(self, index, channel):
        """
        Redis < 5.0 兼容版：ZREMRANGEBYRANK(0, 0) 删除 score 最小成员，
        与原版 ZPOPMIN 语义一致（该处只删除、不使用返回值）。
        """
        connection = self.connection(index)
        await connection.zremrangebyrank(self._backup_channel_name(channel), 0, 0)

    Layer._brpop_with_clean = _brpop_with_clean_compat
    Layer._clean_receive_backup = _clean_receive_backup_compat
    setattr(Layer, _PATCHED_FLAG, True)
    logger.info("[INFO] channels_redis RedisChannelLayer patched for Redis < 5.0 (ZPOPMIN/BZPOPMIN compat)")
    return True
