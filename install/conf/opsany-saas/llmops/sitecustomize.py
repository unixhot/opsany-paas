# -*- coding: utf-8 -*-
"""OpsAny llmops encrypted module loader bootstrap.

镜像内 llmops 代码以 OPSENC1 加密 .pyc 分发，由 /opt/opsany/llmops/_opsany_loader.py
注册 meta_path finder 后才能 import。manage.py / settings.py / wsgi.py 自身会加载
_opsany_loader，但 supervisor 里的 uvicorn / celery / scheduler / worker 入口会直接
import llmops，绕过了这些入口，于是报：
    ImportError: bad magic number in 'llmops': b'OPSE'
在 site-packages 放置本文件后，任何 Python 进程启动时都会先自动加载 loader，
无需再逐个修改启动命令。
"""
import os as _os
import sys as _sys

if "_opsany_loader" not in _sys.modules:
    _lp = "/opt/opsany/llmops/_opsany_loader.py"
    if _os.path.isfile(_lp):
        try:
            import importlib.util as _ilu
            _spec = _ilu.spec_from_file_location("_opsany_loader", _lp)
            _mod = _ilu.module_from_spec(_spec)
            _sys.modules["_opsany_loader"] = _mod
            _spec.loader.exec_module(_mod)
        except Exception:
            # 不让 loader 引导失败影响普通 Python 运行；后续 import 会暴露原始错误
            pass
