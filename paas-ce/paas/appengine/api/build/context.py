# -*- coding: utf-8 -*-
"""构建上下文：决定“用仓库里的 Dockerfile”还是“用平台模板”，并把模板渲染出来。"""
import logging
import shutil

from api.build import templates as tpl

logger = logging.getLogger("root")


def runtime_info(bk_app, deploy_config=None):
    """部署参数默认值。

    4.1 先由平台按语言给默认值（Python: 8080 + /healthz + manage.py migrate），
    后续版本会读仓库里的 app.yml 覆盖，接口保持兼容。
    """
    deploy_config = deploy_config or {}
    variables = tpl.build_vars(bk_app, "test", deploy_config)
    return {
        "runtime": tpl.detect_runtime(bk_app.app_lang),
        "container_port": int(variables["container_port"]),
        "health_path": variables["health_path"],
        "migrate_cmd": variables["migrate_cmd"],
    }


def has_dockerfile(local_dir):
    import os
    return os.path.exists(os.path.join(local_dir, "Dockerfile"))


def render_templates(bk_app, mode, deploy_config, target_dir=None, repo_files=None):
    """渲染模板到本地目录，返回路径。调用方用完请调 cleanup()。

    repo_files 传入仓库的文件清单，用来识别真实运行时（Python / Go）。
    """
    path = tpl.render_templates(bk_app, mode, deploy_config, target_dir=target_dir,
                                repo_files=repo_files)
    logger.info("rendered runtime templates for %s at %s", bk_app.app_code, path)
    return path


def cleanup(path):
    if not path:
        return
    try:
        shutil.rmtree(path, ignore_errors=True)
    except Exception:
        logger.exception("cleanup build context failed: %s", path)
