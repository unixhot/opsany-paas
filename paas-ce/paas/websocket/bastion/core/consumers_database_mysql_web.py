import ast
import asyncio
import time
import json
import logging
import uuid
import base64
import io
import pymysql
import sshtunnel
from sqlparse import parsestream

import settings
import threading
import socket
from six import string_types as basestring

try:
    import openpyxl
    from openpyxl.utils import get_column_letter
except ImportError:
    openpyxl = None

from bastion.component.redis_client_conn import get_redis_dict_data

try:
    unicode = str
except NameError:
    unicode = str
from channels.generic.websocket import WebsocketConsumer
from django_redis import get_redis_connection

try:
    from django.utils.encoding import smart_unicode
except ImportError:
    from django.utils.encoding import smart_str as smart_unicode

from bastion.core.terminal.component import SSHBaseComponent
from bastion.core.status_code import MySQLWebSocketStatusCode
from bastion.component.core import CheckUserHostComponent
from bastion.component.common import GetUserInfo
from bastion.models import HostModel, CredentialModel, HostCredentialRelationshipModel
from bastion.utils.encryption import PasswordEncryption

app_logging = logging.getLogger("app")


class DatabaseMysqlWeb(WebsocketConsumer):
    data_type_dict = {
        "sql": "sql语句查询",
        "sql_run": "心跳：sql正在执行",
        "result": "sql语句查询后获取剩余结果",
        "result_excel": "将sql查询结果导出为Excel",
        "open_database": "切换数据库",
        "default_data": "默认数据",
        "close": "手动关闭数据库",
        "error": "连接错误关闭连接",
    }
    ssh = None
    mysql_conn = None
    mysql_cursor = None
    http_user = True
    channel_session = True
    channel_session_user = True
    first_flag = True
    wait_time = time.time()
    user = None
    cache = get_redis_connection("cache")
    token = ""
    database = None
    session_log = None
    _connection_closed = False
    _mysql_thread = None

    def connect(self):
        # 连接 Websocket
        self.wait_time = time.time()
        self.accept()
        # 验证token
        status, code, data = self.check_token()
        if not status and status is not None:
            self.close_connect(code)
            return
        # self.session_log = self.create_session_log(data)
        self.start_ssh(data)

    def check_token(self):
        request_param = self.get_request_param_dict()
        if not self.token:
            if request_param.get("token"):
                self.token = request_param.get("token")
            else:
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
                return False, MySQLWebSocketStatusCode.ACCESS_ERROR, {}
            return False, MySQLWebSocketStatusCode.USER_ERROR, {}
        return False, MySQLWebSocketStatusCode.PARAM_ERROR, {}

    def get_request_param_dict(self):
        query_string = self.scope.get("query_string").decode()
        request_param = dict([x.split('=', 1) for x in query_string.split('&')])
        return request_param

    def get_cookie(self):
        cookies = None
        cookie = {}
        for header in self.scope['headers']:
            if header[0] == b'cookie':
                cookies = header[1].decode()
                break
        if cookies:
            cookie = dict([cookie.split('=', 1) for cookie in cookies.split('&')])
        return cookie

    def get_link_config(self, token):
        try:
            data = get_redis_dict_data(self.cache, token)
            return True, data
        except Exception as e:
            app_logging.error("[ERROR] Databases web socket, get_link_config error: {}, param: {}".format(
                str(e), str(token))
            )
            return False, {}

    def get_user(self):
        user = GetUserInfo().get_user_info(bk_token=self.scope.get("cookies").get("bk_token"))
        return user

    def check_link_user(self, user_id):
        self.user = self.get_user()
        if self.user:
            try:
                if self.user.id == user_id:
                    return True
                return False
            except Exception as e:
                app_logging.error("[ERROR] Databases web socket, check_link_user error: {}, param: {}".format(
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
            app_logging.error("[ERROR] Databases web socket, check_link_time error: {}".format(str(e)))
            access_ip = ""
        status, _ = CheckUserHostComponent().check_access_strategy(access_data, access_ip)
        return status

    def get_password(self, password):
        """
        密码解密
        """
        try:
            password = PasswordEncryption().decrypt(password)
        except Exception as e:
            app_logging.error("[ERROR] Databases web socket, get_password error: {}".format(str(e)))
            password = ""
        return password

    def close_connect(self, text=None):
        if self._connection_closed:
            return
        self._connection_closed = True
        if text:
            try:
                if not isinstance(text, str):
                    text = json.dumps(text)
            except Exception:
                pass
            try:
                self.send(text_data=text)
            except Exception as e:
                app_logging.warning("[WARN] Databases web socket, close_connect send error: {}".format(str(e)))
        time.sleep(1)
        try:
            self.close()
        except Exception:
            pass
        self._cleanup_resources()
        return

    def _cleanup_resources(self):
        if self.mysql_cursor:
            try:
                self.mysql_cursor.close()
            except Exception:
                pass
            self.mysql_cursor = None
        if self.mysql_conn:
            try:
                self.mysql_conn.close()
            except Exception:
                pass
            self.mysql_conn = None
        if self.ssh:
            try:
                self.ssh.close()
            except Exception:
                pass
            self.ssh = None

    def start_ssh(self, data):
        try:
            timeout = int(data.get("timeout", 10))
        except Exception:
            timeout = 10
        if not data.get("cache"):
            host_id = data.get("host_id")
            credential_host_id = data.get("credential_host_id")
            password = data.get("password")
            credential_host = HostCredentialRelationshipModel.fetch_one(id=credential_host_id)
            self.database = HostModel.fetch_one(id=host_id)
            if (not self.database) or (not credential_host):
                self.close_connect(MySQLWebSocketStatusCode.PARAM_ERROR)
                return
            if self.database.resource_type != HostModel.RESOURCE_DATABASE:
                self.close_connect(MySQLWebSocketStatusCode.HOST_TYPE_ERROR)
                return
            if credential_host.credential.login_type == CredentialModel.LOGIN_AUTO:
                password = self.get_password(credential_host.credential.login_password)
            network_proxy = self.database.network_proxy
            dic = {
                "host": self.database.host_address,
                "port": self.database.port,
                "user": credential_host.credential.login_name,
                "password": password,
                "ssl_ca": False,
                "connect_timeout": timeout,
                "charset": "utf8"
            }
            if network_proxy:
                network_dict = {
                    "ssh_address_or_host": (network_proxy.linux_ip, network_proxy.linux_port),
                    "ssh_username": network_proxy.linux_login_name,
                    "ssh_password": self.get_password(network_proxy.linux_login_password),
                    "remote_bind_address": (self.database.host_address, self.database.port),
                }
                try:
                    self.ssh = sshtunnel.SSHTunnelForwarder(**network_dict)
                    self.ssh.start()
                    # 隧道在本机监听，pymysql 必须连本地端口，不能用 remote_bind 的数据库 IP
                    dic["host"] = self.ssh.local_bind_host or "127.0.0.1"
                    dic["port"] = self.ssh.local_bind_port
                except Exception as e:
                    app_logging.error("[ERROR] ssh_tunnel_forwarder_error: {}".format(str(e)))
                    self.close_connect(MySQLWebSocketStatusCode.DATABASE_PROXY_ERROR)
                    return
            # print("dicdic", dic)
            try:
                self.mysql_conn = pymysql.connect(**dic)
                self.mysql_cursor = self.mysql_conn.cursor(cursor=pymysql.cursors.DictCursor)
                try:
                    default_data = json.dumps(self._get_default_data())
                    self.send(text_data=(default_data))
                except Exception as e:
                    app_logging.info("default_data_error: %s", e)
                    self.send(text_data=json.dumps(MySQLWebSocketStatusCode.DATA_CHECK_ERROR))
            except Exception as e:
                logging.info("pymysql.connect_error" + str(e))
                self.close_connect(MySQLWebSocketStatusCode.DATABASE_CHECK_ERROR)
                return

        sshterminal = MySQLThread(self, self.mysql_conn, self.mysql_cursor, self.user.username, self.token,
                                  ssh_type=self.database.resource_type)
        sshterminal.daemon = True
        sshterminal.start()
        self._mysql_thread = sshterminal

    def _get_default_data(self, database=None):
        default_database = ["mysql", "information_schema", "performance_schema", "sys"]
        all_databases_sql = """show databases;"""
        database_table_fields_sql = """SELECT information_schema.COLUMNS.TABLE_SCHEMA,information_schema.COLUMNS.TABLE_NAME,information_schema.COLUMNS.COLUMN_NAME,information_schema.COLUMNS.COLUMN_TYPE FROM information_schema.COLUMNS where information_schema.COLUMNS.TABLE_SCHEMA=\"{}\";"""
        open_database_sql = """use `{}`;"""

        dic = {"data_type": "default_data"}
        all_databases = self._clean_databases(self._execute_sql(all_databases_sql))
        dic["databases"] = all_databases
        if database:
            if database not in all_databases:
                dic.update({"open_database": database, "open_database_tables": [],
                            "error": "1049 - Unknown database '{}'".format(database)})
                return dic
            open_database = database
        else:
            open_database = ""
            for database in all_databases:
                if database not in default_database:
                    open_database = database
                    break
            if not open_database:
                open_database = all_databases[0]

            # open_database = "bastion"

        dic.update(
            open_database=open_database,
            open_database_tables=self._clean_database_table(
                self._execute_sql(database_table_fields_sql.format(open_database)))
        )
        res = self._execute_sql(open_database_sql.format(open_database))
        return dic

    def _clean_databases(self, all_databases):
        li = []
        if isinstance(all_databases, list):
            for d in all_databases:
                li.append(d.get("Database"))
            return li

        return all_databases

    def _clean_database_table(self, tables_data):
        dic = {"tables": [], "database": ""}
        if tables_data:
            dic["database"] = tables_data[0].get("TABLE_SCHEMA")
        tables = {}  # type dict
        for i in tables_data:
            # fields = {"fields_name": i.get("COLUMN_NAME"), "fields_type": i.get("COLUMN_TYPE")}
            fields = [i.get("COLUMN_NAME"), i.get("COLUMN_TYPE")]
            table_name = i.get("TABLE_NAME")
            columns = tables.get(table_name) or []
            if columns:
                columns.append(fields)
                tables[table_name] = columns
            else:
                tables[table_name] = [fields]

        for k, v in tables.items():
            dic["tables"].append({"table_name": k, "column_list": v})
        return dic

    def _execute_sql(self, sql):
        self.mysql_cursor.execute(sql)
        self.mysql_conn.commit()
        return self.mysql_cursor.fetchall()

    def disconnect(self, close_code):
        if self._connection_closed:
            return
        self._connection_closed = True
        # 停止 MySQLThread
        if self._mysql_thread:
            try:
                self._mysql_thread.stop()
            except Exception:
                pass
        # 发送关闭消息让线程退出
        try:
            self.queue.publish(self.channel_name, 'close')
        except Exception:
            pass
        if self._mysql_thread:
            try:
                self._mysql_thread.join(timeout=3)
            except Exception:
                pass
        self._mysql_thread = None
        self._cleanup_resources()

    _queue_instance_class = None

    @property
    def queue(self):
        cls = type(self)
        if cls._queue_instance_class is None:
            cls._queue_instance_class = SSHBaseComponent().get_redis_instance()
        return cls._queue_instance_class

    def receive(self, text_data=None, bytes_data=None, **kwargs):
        status, code, data = self.check_token()
        if not status and status is not None:
            self.close_connect(code)
            return
        try:
            self.queue.publish(self.channel_name, text_data)
        except socket.error:
            self.disconnect(1000)
            return
        except ValueError:
            if self.first_flag:
                self.first_flag = False
            self.queue.publish(self.channel_name, smart_unicode(text_data))
        except Exception as e:
            self.disconnect(1000)
            return


class MySQLThread(threading.Thread):
    """
    Thread class with a stop() method. The thread itself has to check
    regularly for the stopped() condition.
    """

    def __init__(self, websocket, mysql_conn: pymysql.connect, mysql_cursor: pymysql.cursors.Cursor, opt_name, token,
                 elementid=None, ssh_type="host"):
        super(MySQLThread, self).__init__()
        self._stop_event = threading.Event()
        self.websocket = websocket
        self.mysql_conn = mysql_conn
        self.mysql_cursor = mysql_cursor
        self.ssh_base_component = SSHBaseComponent()
        self.token = token
        self.elementid = elementid
        self.opt_name = opt_name
        self.queue = self.redis_queue()
        self.result_dict = {}
        self.ssh_type = ssh_type  # ssh  mysql  redis  mongo
        self.run_sql = False  # 防止执行超长命令超过待机时间时退出问题

    def stop(self):
        self._stop_event.set()

    def stopped(self):
        return self._stop_event.is_set()

    def redis_queue(self):
        redis_instance = self.ssh_base_component.get_redis_instance()
        redis_sub = redis_instance.pubsub()
        if self.elementid:
            redis_sub.subscribe(self.elementid.rsplit('_')[0])
        else:
            redis_sub.subscribe(self.websocket.channel_name)
        return redis_sub

    def check_timeout_close(self):
        # 空闲超时退出
        current_time = time.time()
        if int(current_time - self.websocket.wait_time) > settings.TERMINAL_TIMEOUT:
            # self.websocket.send(json.dumps(MySQLWebSocketStatusCode.LEAVE_TIME_OUT))
            # self.websocket.disconnect(1001)
            self.websocket.close_connect(MySQLWebSocketStatusCode.LEAVE_TIME_OUT)

    def sql_queryset_id(self):
        return str(uuid.uuid4())

    def _handler_command(self, text):
        self.websocket.wait_time = time.time()
        if isinstance(text['data'], (str, basestring, unicode, bytes)):
            try:
                raw = text['data']
                if isinstance(raw, bytes):
                    raw = raw.decode('utf8')
                # 先尝试安全的 ast.literal_eval（处理 Python 字面量）
                try:
                    data = ast.literal_eval(raw)
                except (ValueError, SyntaxError, MemoryError):
                    data = json.loads(raw)
            except (json.JSONDecodeError, TypeError):
                data = text['data']
        else:
            data = text['data']
        try:
            if not isinstance(data, (dict, list)):
                data = json.loads(data)
        except Exception as e:
            app_logging.warning("_handler_command_error: %s", e)
        return data

    def _handler_sql_result(self, res_list):
        if res_list:
            new_list = []
            if isinstance(res_list, list):
                for res in res_list:
                    if isinstance(res, dict):
                        for k, v in res.items():
                            # datetime.datetime
                            if not isinstance(v, (int, bool, float)):
                                res[k] = str(v)
                        # new_list.append(list(res.values()))
                # new_list.insert(0, list(res_list[0].keys()))

            # return new_list
        # else:
        #     return res_list
        return res_list

    def _run_sql(self, data):
        sql_str = data.get("sql")
        limit = data.get("limit")
        offset = data.get("offset")
        try:
            limit = int(limit)
        except Exception:
            limit = 20
        # sql_list = [str(s.replace("\n", "").strip()) + ";" for s in sql_str.split(";") if s.replace("\n", "").strip()]
        sql_list = [str(sql).replace("\n", "").replace("\r", "").strip() for sql in parsestream(sql_str)]

        sql_return = {"data_type": "sql"}
        is_stop = False
        line = 0
        data_list = []
        message = []
        self.result_dict = {}
        for sql in sql_list:
            line += 1
            t1 = time.time()
            if not is_stop:
                try:
                    self.mysql_cursor.execute(sql)
                    self.mysql_conn.commit()
                    rowcount = self.mysql_cursor.rowcount
                    # res_list = self.mysql_cursor.fetchmany(size)
                    res_list = self.mysql_cursor.fetchall()

                    res_list = self._handler_sql_result(res_list)
                    if res_list:
                        result_id = self.sql_queryset_id()
                        # 限制缓存结果集行数，防止 OOM
                        MAX_CACHED_ROWS = 5000
                        if len(res_list) > MAX_CACHED_ROWS:
                            self.result_dict[result_id] = res_list[:MAX_CACHED_ROWS]
                        else:
                            self.result_dict[result_id] = res_list
                        limit_data = res_list[:limit]
                        data_list.append({"rowcount": rowcount, "result_data": limit_data, "result_id": result_id})
                    t2 = time.time()
                    message.append(
                        {"sql": sql, "message": "OK", "rowcount": rowcount, "execute_time": round(t2 - t1, 6),
                         "status": 1, "result": "结果集{}".format(line)})
                except Exception as e:
                    is_stop = True
                    try:
                        args = e.args
                        if isinstance(args, tuple):
                            error_str = " - ".join([str(i) for i in args])
                        else:
                            error_str = str(args)
                    except Exception:
                        error_str = str(e)
                    t2 = time.time()
                    message.append(
                        {"sql": sql, "message": str(error_str), "execute_time": round(t2 - t1, 6), "status": 0})
            else:
                message.append({"sql": sql, "message": "终止执行", "execute_time": 0, "status": 2})
        sql_return.update(data_list=data_list, message=message)
        self.websocket.send(json.dumps(sql_return))

    def _sql_result(self, data):
        result_id = data.get("result_id")
        try:
            limit = int(data.get("limit"))
        except Exception:
            limit = 20
        try:
            offset = int(data.get("offset"))
        except Exception:
            offset = 0
        # res = self.mysql_cursor.fetchmany(size)
        if self.result_dict.get(result_id):
            res = self.result_dict.get(result_id)[offset: offset + limit]
        else:
            res = []

        sql_return = {"data_type": "result",
                      "data_list": [{"rowcount": len(self.result_dict.get(result_id)), "result_data": res}]}
        self.websocket.send(json.dumps(sql_return))


    def _sql_result_export(self, data):
        result_id = data.get("result_id")
        all_res_list = self.result_dict.get(result_id)

        # 结果集不存在
        if not all_res_list:
            sql_return = {"data_type": "result_excel", "error": "结果集不存在或已失效，请重新执行查询"}
            self.websocket.send(json.dumps(sql_return, ensure_ascii=False))
            return

        # ---------- 分页处理 ----------
        try:
            limit = int(data.get("limit"))
        except Exception:
            limit = 0
        try:
            offset = int(data.get("offset"))
        except Exception:
            offset = 0
        export_all = data.get("export_all")
        if isinstance(export_all, basestring):  # 前端可能传字符串 "true"/"false"
            export_all = export_all.lower() in ("true", "1", "yes")
        total_rowcount = len(all_res_list)

        if export_all or limit <= 0:
            # 导出全量
            res_list = all_res_list
            offset = 0
            limit = total_rowcount
        else:
            # 导出指定页（与 _sql_result 分页逻辑保持一致）
            if offset < 0:
                offset = 0
            res_list = all_res_list[offset: offset + limit]

        if not res_list:
            sql_return = {"data_type": "result_excel", "error": "当前页无数据（offset={0}, limit={1}, 总行数={2}）".format(
                offset, limit, total_rowcount)}
            self.websocket.send(json.dumps(sql_return, ensure_ascii=False))
            return

        # 公共返回字段：total_rowcount 为结果集总行数，export_rowcount 为本次实际导出行数
        base_info = {
            "rowcount": total_rowcount,
            "export_rowcount": len(res_list),
            "offset": offset,
            "limit": limit,
        }

        # openpyxl 未安装，降级返回 CSV 格式的 base64 数据
        if openpyxl is None:
            try:
                csv_buffer = io.StringIO()
                first_row = res_list[0]
                if isinstance(first_row, dict):
                    headers = list(first_row.keys())
                    csv_buffer.write(",".join(
                        ['"%s"' % str(h).replace('"', '""') for h in headers]
                    ) + "\n")
                    for row in res_list:
                        csv_buffer.write(",".join(
                            ['"%s"' % str(row.get(h, "")).replace('"', '""') for h in headers]
                        ) + "\n")
                else:
                    for row in res_list:
                        csv_buffer.write(str(row) + "\n")
                csv_data = csv_buffer.getvalue().encode("utf-8-sig")
                file_b64 = base64.b64encode(csv_data).decode("ascii")
                timestamp = time.strftime("%Y%m%d_%H%M%S")
                # 指定页导出时文件名带上页码区间，便于区分
                if limit < total_rowcount:
                    filename = "query_result_{}_{}-{}.csv".format(
                        timestamp, offset + 1, offset + len(res_list))
                else:
                    filename = "query_result_{}.csv".format(timestamp)
                sql_return = {
                    "data_type": "result_excel",
                    "filename": filename,
                    "file_data": file_b64,
                    "mime_type": "text/csv",
                }
                sql_return.update(**base_info)
            except Exception as e:
                app_logging.error("[ERROR] _sql_result_excel csv fallback error: {}".format(str(e)))
                sql_return = {"data_type": "result_excel", "error": "导出失败: {}".format(str(e))}
            self.websocket.send(json.dumps(sql_return, ensure_ascii=False))
            return

        # 使用 openpyxl 生成 xlsx
        try:
            wb = openpyxl.Workbook()
            ws = wb.active
            ws.title = "查询结果"

            first_row = res_list[0]
            if isinstance(first_row, dict):
                # 从第一行数据中提取列名（保持字典顺序）
                headers = list(first_row.keys())
                # 写入表头
                for col_idx, header in enumerate(headers, start=1):
                    cell = ws.cell(row=1, column=col_idx, value=str(header))
                    cell.font = openpyxl.styles.Font(bold=True)
                # 写入数据行
                for row_idx, row_data in enumerate(res_list, start=2):
                    for col_idx, header in enumerate(headers, start=1):
                        value = row_data.get(header, "")
                        # _handler_sql_result 已将非数值类型转为字符串
                        # 但保险起见再处理一次 None 和特殊类型
                        if value is None:
                            value = ""
                        elif not isinstance(value, (int, float, bool, str)):
                            value = str(value)
                        ws.cell(row=row_idx, column=col_idx, value=value)

                # 自动调整列宽（限制最大宽度，避免过宽）
                for col_idx, header in enumerate(headers, start=1):
                    col_letter = get_column_letter(col_idx)
                    max_len = len(str(header))
                    # 采样前 100 行计算最大宽度
                    for row_data in res_list[:100]:
                        cell_val = str(row_data.get(header, ""))
                        if len(cell_val) > max_len:
                            max_len = len(cell_val)
                    # 限制列宽在 10~50 之间
                    adjusted_width = min(max(max_len + 2, 10), 50)
                    ws.column_dimensions[col_letter].width = adjusted_width
            else:
                # 非 dict 结构，逐行写入
                for row_idx, row_data in enumerate(res_list, start=1):
                    if isinstance(row_data, (list, tuple)):
                        for col_idx, val in enumerate(row_data, start=1):
                            ws.cell(row=row_idx, column=col_idx, value=str(val))
                    else:
                        ws.cell(row=row_idx, column=1, value=str(row_data))

            # 冻结首行（表头）
            ws.freeze_panes = "A2"

            # 写入内存 buffer
            xlsx_buffer = io.BytesIO()
            wb.save(xlsx_buffer)
            xlsx_data = xlsx_buffer.getvalue()

            # base64 编码
            file_b64 = base64.b64encode(xlsx_data).decode("ascii")
            timestamp = time.strftime("%Y%m%d_%H%M%S")
            # 指定页导出时文件名带上行号区间，便于区分
            if len(res_list) < total_rowcount:
                filename = "query_result_{}_{}-{}.xlsx".format(
                    timestamp, offset + 1, offset + len(res_list))
            else:
                filename = "query_result_{}.xlsx".format(timestamp)

            sql_return = {
                "data_type": "result_excel",
                "filename": filename,
                "file_data": file_b64,
                "mime_type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            }
            sql_return.update(**base_info)
            self.websocket.send(json.dumps(sql_return, ensure_ascii=False))

        except Exception as e:
            app_logging.error("[ERROR] _sql_result_excel error: {}".format(str(e)))
            sql_return = {"data_type": "result_excel", "error": "导出Excel失败: {}".format(str(e))}
            self.websocket.send(json.dumps(sql_return, ensure_ascii=False))

    def _cut_database(self, data):
        self.result_dict = {}
        database = data.get("database")
        self.websocket.send(json.dumps(self.websocket._get_default_data(database)))

    def _default_data(self, data):
        self.result_dict = {}
        self.websocket.send(json.dumps(self.websocket._get_default_data()))

    def run(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            while not self._stop_event.is_set():
                if self.run_sql is False:
                    self.check_timeout_close()
                else:
                    self.run_sql = False
                    self.websocket.send(json.dumps({"data_type": "sql_run", "status": 0}))
                text = self.queue.get_message(timeout=1.0)
                if text:
                    try:
                        data = self._handler_command(text)
                        if isinstance(data, dict):
                            data_type = data.get("data_type")  # sql, default_data, open_database
                            """
                            1sql语句查询传参：{"data_type": "sql", "sql": "use control;select * from task_record;", "size": 20} {"data_type": "sql", "sql": "select * from user_info", "size": 50}
                            1sql语句查询返回：{
                                'data_type': 'sql', 
                                'data_list': [
                                    {
                                        'rowcount': 287596, 
                                        'result_data': [{'id': 609}]
                                    }
                                ], 
                                "message": [
                                    {'sql': 'select * from task_record;', 'message': 'OK', 'execute_time': 11.332820177078247}
                                ]
                            }
                            2sql获取剩余返回值传参: {"data_type": "result", "size": 20}
                            2sql获取剩余返回值返回: {"data_type": "result", "data_list": [
                                    {
                                        "rowcount": 287596, 
                                        "result_data": [{"id": 609}]
                                    }
                                ], 

                            3sql切换数据库传参：{"data_type": "open_database", "database": "control"}
                            3sql切换数据库返回：{
                                "data_type": "default_data",
                                "databases": ["information_schema", "agile",],
                                "open_database": "bastion",
                                "open_database_tables": {
                                    "tables": {
                                        [
                                            {"table_name": "account_user", "column_list": [["id", "int(11)"], ["password", "varchar(128)"],]},
                                            {"table_name": "account_user_groups", "column_list": [["id", "int(11)"], ["user_id", "int(11)"],]}
                                        ]
                                    }
                                }
                            }
                            """

                            if data_type == "sql":  # 执行SQL语句
                                self.run_sql = True
                                self._run_sql(data)
                            elif data_type == "result":  # 获取上一次查询集
                                self._sql_result(data)
                            elif data_type == "result_export":  # 获取上一次查询集并导出
                                self._sql_result_export(data)
                            elif data_type == "open_database":  # 切换数据库
                                self._cut_database(data)
                            elif data_type == "default_data":  # 初始数据
                                self._default_data(data)
                            elif data_type == "close":  # 主动关闭
                                self.websocket.close_connect(MySQLWebSocketStatusCode.CLOSE_SUCCESS)
                    except Exception as e:
                        app_logging.warning("MySQLThread_run_ while_not_self._stop_event.is_set" + str(e))
                        dic = MySQLWebSocketStatusCode.SERVER_ERROR
                        dic["message"] = dic["message"].format(str(e))
                        self.websocket.send(json.dumps(dic))

        except Exception as e:
            app_logging.warning("MySQLThread_run_mysql_error" + str(e))
            dic = MySQLWebSocketStatusCode.SERVER_ERROR
            dic["message"] = dic["message"].format(str(e))
            self.websocket.send(json.dumps(dic))
        finally:
            try:
                self.websocket.send(json.dumps(MySQLWebSocketStatusCode.CHANNEL_CREATE_ERROR))
            except Exception:
                pass
            try:
                self.websocket.close_connect()
            except Exception:
                pass
            # 清理 Redis pub/sub 订阅
            try:
                self.queue.unsubscribe()
                self.queue.close()
            except Exception:
                pass
            loop.close()
            time.sleep(2)
