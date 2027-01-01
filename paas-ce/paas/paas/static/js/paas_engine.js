/**
* Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
* Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
* Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
* http://opensource.org/licenses/MIT
* Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
*/
/*
 * 主机管理
 *
 * 4.1 起这一页从「服务器信息（只有 PaaSAgent）」升级成「主机管理（PaaSAgent / SSH / Kubernetes）」。
 * 添加/编辑走弹窗，弹窗里可以先「测试连接」再保存，避免存了一条连不上的机器才发现。
 *
 * 兼容说明：新类型只有在 appengine 打开开关后才会出现在下拉里；
 * 开关关闭时默认仍然是 PaaSAgent，老用户的交互与升级前一致。
 */
(function () {
    var DEFAULT_DATA_ROOT = '/data/opsany/apps';
    // 4.1 之前的默认值。切换类型时如果用户没改过（仍是这个值），跟随换成新默认值
    var LEGACY_DATA_ROOT = '/opt/opsany/apps';
    // 记住用户上次选过的主机类型，避免每次都从默认值开始
    var TYPE_STORAGE_KEY = 'opsany_host_type';

    var meta = {
        new_host_types_enabled: false,
        k8s_enabled: false,
        nginx_managed: false
    };

    // 上一次生效的类型，用来判断“是否发生了类型切换”
    var lastType = null;

    // 把 HTTP 失败翻译成可读原因。
    // 这页的「请求失败」多数不是应用引擎挂了，而是会话过期（403）、网关超时（504）之类，
    // 原来统一提示「请确认应用引擎服务正常」会把排查方向带偏。
    function describeHttpFailure(xhr) {
        var code = xhr && xhr.status;
        if (!code) {
            return '（网络中断或请求被浏览器拦截）';
        }
        var reason = {
            401: '登录态已失效，请重新登录',
            403: '会话已失效或 CSRF 校验失败，请刷新页面后重试',
            404: '接口不存在，可能是前后端版本不一致',
            502: '后端服务不可用',
            504: '网关超时，主机探测耗时过长'
        }[code];
        return '（HTTP ' + code + (reason ? '：' + reason : '') + '）';
    }

    function tips(content, icon) {
        art.dialog({id: 'bktips', width: 420, icon: icon || 'error', lock: true, content: content}).time(3);
    }

    function tipsOk(content) {
        art.dialog({id: 'bktips', width: 300, icon: 'succeed', lock: true, content: content}).time(1);
    }

    // ------------------------------------------------------------------
    // 表单显隐与默认值
    // ------------------------------------------------------------------
    function currentType() {
        return $('#f_host_type').val() || 'agent';
    }

    // 当前环境下下拉里真正可选的类型
    function enabledTypes() {
        var list = ['agent'];
        if (meta.new_host_types_enabled) {
            list.push('ssh');
        }
        if (meta.k8s_enabled) {
            list.push('k8s');
        }
        return list;
    }

    function readSavedType() {
        try {
            return window.localStorage.getItem(TYPE_STORAGE_KEY);
        } catch (e) {
            // 隐私模式 / 禁用存储时直接退化，不影响功能
            return null;
        }
    }

    function saveType(type) {
        try {
            window.localStorage.setItem(TYPE_STORAGE_KEY, type);
        } catch (e) {
            // 同上，忽略
        }
    }

    function defaultType() {
        // 优先级：上次选过的（且当前可用）> 新类型可用则 SSH > PaaSAgent
        // 老环境开关没开时只有一个选项，行为和升级前一致
        var saved = readSavedType();
        if (saved && enabledTypes().indexOf(saved) >= 0) {
            return saved;
        }
        return meta.new_host_types_enabled ? 'ssh' : 'agent';
    }

    // 密码与私钥是两个控件：密码用 type=password 遮罩，私钥用多行 textarea。
    // 取值一律走这里，避免两处各自读错控件。
    function credentialInput() {
        return $('#f_auth_type').val() === 'key' ? $('#f_credential') : $('#f_credential_pwd');
    }

    // 🔴 不能对 input 用 jQuery 的 attr('type', ...)：jQuery 1.8.2 会直接抛
    //    "type property can't be changed"，导致整个调用链中断（表现为点「添加主机」没反应）。
    //    type 是 input 的原生可写属性，直接赋值即可。
    function setCredentialInputType(type) {
        var el = $('#f_credential_pwd')[0];
        if (!el) {
            return;
        }
        try {
            el.type = type;
        } catch (e) {
            // 极端环境（老 IE 对某些 input 不允许改 type）下也不能让它中断 resetForm，
            // 否则整个「添加主机」弹窗都打不开
        }
    }

    // 切回密码模式时把眼睛复位成「隐藏」状态
    function resetCredentialEye() {
        setCredentialInputType('password');
        $('#credential_eye .glyphicon')
            .removeClass('glyphicon-eye-open')
            .addClass('glyphicon-eye-close');
    }

    function applyType(type) {
        $('.host-fields').hide();
        $('.host-fields[data-for="' + type + '"]').show();

        var tipMap = {
            agent: 'PaaSAgent：需要先在目标机器上安装并启动 PaaSAgent',
            ssh: 'SSH 主机：目标机器只需 sshd + docker，平台会通过 SSH 在上面构建镜像并启动容器',
            k8s: 'Kubernetes：镜像需提前推到集群可访问的仓库'
        };
        $('#host_type_tip').text(tipMap[type] || '');

        $('#host_nginx_tip').toggle(!!meta.new_host_types_enabled && !meta.nginx_managed && type !== 'agent');

        // 切换类型时数据目录跟随：用户没动过（仍是旧默认值或为空）才替换，改过就尊重原值
        if (lastType && lastType !== type && type === 'ssh') {
            var root = $.trim($('#f_data_root').val());
            if (!root || root === LEGACY_DATA_ROOT) {
                $('#f_data_root').val(DEFAULT_DATA_ROOT);
            }
        }
        lastType = type;

        if (type === 'ssh') {
            var isKey = $('#f_auth_type').val() === 'key';
            var editing = !!$('#f_server_id').val();
            $('#credential_label').text(isKey ? 'SSH 私钥' : 'SSH 密码');
            // 密码框与私钥框互斥显示
            $('#credential_pwd_group').toggle(!isKey);
            $('#f_credential').toggle(isKey);
            if (isKey) {
                $('#f_credential').attr('placeholder', editing
                    ? '留空表示不修改已有凭据'
                    : '请粘贴私钥内容：-----BEGIN OPENSSH PRIVATE KEY-----');
            } else {
                $('#f_credential_pwd').attr('placeholder', editing
                    ? '留空表示不修改已有凭据'
                    : '请输入 SSH 密码');
            }
        }
    }

    function resetForm() {
        $('#f_server_id').val('');
        $('#f_server_ip').val('');
        $('#f_is_test_host').prop('checked', true);
        $('#f_is_prod_host').prop('checked', true);
        $('#f_server_port').val('4245');
        $('#f_app_port').val('8085');
        $('#f_ssh_port').val('22');
        $('#f_ssh_user').val('root');
        $('#f_auth_type').val('password');
        $('#f_data_root').val(DEFAULT_DATA_ROOT);
        $('#f_credential, #f_credential_pwd').val('');
        resetCredentialEye();
        $('#f_k8s_api').val('');
        $('#f_k8s_namespace').val('default');
        $('#f_kubeconfig').val('');
        $('#f_info').val('');
        clearFormError();
        clearTestResult();
        // 重置切换基准，避免把“打开弹窗”当成一次类型切换
        lastType = null;
        $('#f_host_type').val(defaultType());
        applyType(currentType());
    }

    // 弹窗内的校验错误：不能用 art.dialog，会被 bootstrap modal（z-index 1050）盖住
    function showFormError(message) {
        $('#host_form_error').text(message).show();
        // 把用户视线带到出错位置
        var top = $('#host_modal .modal-body').offset();
        if (top) {
            $('#host_modal .modal-body').animate({scrollTop: 0}, 150);
        }
    }

    function clearFormError() {
        $('#host_form_error').text('').hide();
    }

    function clearTestResult() {
        $('#host_test_result_box').hide();
        $('#host_test_result').html('');
    }

    function showTestResult(ok, title, details) {
        var html = '<div style="color:' + (ok ? '#3c763d' : '#a94442') + ';font-weight:bold;margin-bottom:6px;">'
            + title + '</div>';
        if (details && details.length) {
            html += '<div style="color:#666;">';
            for (var i = 0; i < details.length; i++) {
                html += '<div>' + details[i].item + '：' + details[i].value + '</div>';
            }
            html += '</div>';
        }
        $('#host_test_result').html(html);
        $('#host_test_result_box').show();
    }

    // ------------------------------------------------------------------
    // 收集表单
    // ------------------------------------------------------------------
    function collectForm() {
        var type = currentType();
        var payload = {
            server_id: $('#f_server_id').val(),
            host_type: type,
            server_ip: $.trim($('#f_server_ip').val()),
            is_test_host: $('#f_is_test_host').prop('checked') ? 1 : 0,
            is_prod_host: $('#f_is_prod_host').prop('checked') ? 1 : 0,
            info: $('#f_info').val()
        };

        if (type === 'agent') {
            payload.server_port = $('#f_server_port').val();
            payload.app_port = $('#f_app_port').val();
        } else if (type === 'ssh') {
            payload.ssh_port = $('#f_ssh_port').val();
            payload.ssh_user = $.trim($('#f_ssh_user').val());
            payload.auth_type = $('#f_auth_type').val();
            payload.credential = credentialInput().val();
            payload.data_root = $.trim($('#f_data_root').val());
        } else if (type === 'k8s') {
            payload.k8s_api = $.trim($('#f_k8s_api').val());
            payload.k8s_namespace = $.trim($('#f_k8s_namespace').val()) || 'default';
            payload.kubeconfig = $('#f_kubeconfig').val();
        }
        return payload;
    }

    function validate(payload) {
        clearFormError();

        if (!payload.server_ip) {
            showFormError('请输入服务器 IP');
            $('#f_server_ip').focus();
            return false;
        }

        if (!payload.is_test_host && !payload.is_prod_host) {
            showFormError('请至少勾选一个可用环境（测试 / 生产）');
            return false;
        }

        if (payload.host_type === 'agent') {
            if (!UTILS.isInt(payload.server_port) || parseInt(payload.server_port, 10) < 1
                || parseInt(payload.server_port, 10) > 65535) {
                showFormError('请输入正确的 Agent 端口（1-65535）');
                $('#f_server_port').focus();
                return false;
            }
            if (!UTILS.isInt(payload.app_port) || parseInt(payload.app_port, 10) < 1
                || parseInt(payload.app_port, 10) > 65535) {
                showFormError('请输入正确的 App 服务端口（1-65535）');
                $('#f_app_port').focus();
                return false;
            }
        } else if (payload.host_type === 'ssh') {
            if (!payload.ssh_port) {
                showFormError('请输入 SSH 端口');
                $('#f_ssh_port').focus();
                return false;
            }
            if (!UTILS.isInt(payload.ssh_port) || parseInt(payload.ssh_port, 10) < 1
                || parseInt(payload.ssh_port, 10) > 65535) {
                showFormError('SSH 端口必须是 1-65535 之间的整数');
                $('#f_ssh_port').focus();
                return false;
            }
            if (!payload.ssh_user) {
                showFormError('请输入 SSH 用户名');
                $('#f_ssh_user').focus();
                return false;
            }
            if (!payload.data_root) {
                showFormError('请输入数据目录');
                $('#f_data_root').focus();
                return false;
            }
            // 编辑时留空表示沿用已有凭据；新增时必须填
            if (!payload.server_id && !$.trim(payload.credential)) {
                showFormError('请输入 SSH 密码（或切换到“SSH 私钥”填写私钥内容）');
                credentialInput().focus();
                return false;
            }
        } else if (payload.host_type === 'k8s') {
            if (!payload.server_id && !$.trim(payload.kubeconfig)) {
                showFormError('首次添加 Kubernetes 主机时，kubeconfig 不能为空');
                return false;
            }
        }
        return true;
    }

    // ------------------------------------------------------------------
    // 弹窗
    // ------------------------------------------------------------------
    function openModal() {
        $('#host_modal').modal('show');
    }

    function closeModal() {
        $('#host_modal').modal('hide');
    }

    // 能力开关：只有 appengine 打开了新类型，才显示 SSH / K8s 选项
    function loadMeta(callback) {
        $.get(BLUEKING.config.paas_host() + 'engine/server/meta/', function (data) {
            meta = $.extend(meta, (data && data.data) || {});
            if (meta.new_host_types_enabled) {
                $('.opt-new-type').show();
            }
            if (meta.k8s_enabled) {
                $('.opt-new-type[value="k8s"]').prop('disabled', false).show();
            }
            if (callback) {
                callback();
            }
        }, 'json');
    }

    // ------------------------------------------------------------------
    // 页面事件
    // ------------------------------------------------------------------
    $('.env_add_btn').on('click', function () {
        resetForm();
        $('#host_modal_title').text('添加主机');
        openModal();
        setTimeout(function () { $('#f_server_ip').focus(); }, 300);
        return false;
    });

    $('#f_host_type').on('change', function () {
        applyType(currentType());
        // 只在用户主动切换时记偏好；编辑已有主机时是程序赋值，不会触发 change
        saveType(currentType());
        clearFormError();
        clearTestResult();
    });

    $('#host_modal').on('input change', 'input, select, textarea', function () {
        clearFormError();
    });

    $('#f_auth_type').on('change', function () {
        // 认证方式切换后旧输入作废：避免把密码当私钥提交
        $('#f_credential, #f_credential_pwd').val('');
        resetCredentialEye();
        clearFormError();
        clearTestResult();
        applyType(currentType());
    });

    // 密码可见性切换：默认遮罩，点小眼睛临时明文查看
    function toggleCredentialVisible() {
        var input = $('#f_credential_pwd')[0];
        if (!input) {
            return;
        }
        var hidden = input.type === 'password';
        // 同上，必须用原生属性赋值，不能用 attr('type', ...)
        input.type = hidden ? 'text' : 'password';
        $('#credential_eye .glyphicon')
            .toggleClass('glyphicon-eye-open', hidden)
            .toggleClass('glyphicon-eye-close', !hidden);
    }

    $('#credential_eye').on('click', toggleCredentialVisible)
        .on('keydown', function (e) {
            if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault();
                toggleCredentialVisible();
            }
        });

    // 弹窗内「测试连接」：未保存也能测，先验证再保存
    $('#host_test_btn').on('click', function () {
        var btn = $(this);
        var payload = collectForm();
        if (!validate(payload)) {
            return false;
        }

        clearTestResult();
        btn.prop('disabled', true).text('测试中...');
        $.post(BLUEKING.config.paas_host() + 'engine/server/test/', payload, function (data) {
            btn.prop('disabled', false).html('<span class="glyphicon glyphicon-flash"></span> 测试连接');
            var details = (data.data && data.data.details) || [];
            if (data.result) {
                showTestResult(true, data.message || '连接测试通过', details);
            } else {
                showTestResult(false, data.message || '连接测试未通过', details);
            }
        }, 'json').fail(function (xhr) {
            btn.prop('disabled', false).html('<span class="glyphicon glyphicon-flash"></span> 测试连接');
            showTestResult(false, '请求失败' + describeHttpFailure(xhr) + '，请确认应用引擎服务正常', []);
        });
        return false;
    });

    $('#host_save_btn').on('click', function () {
        var btn = $(this);
        var payload = collectForm();
        if (!validate(payload)) {
            return false;
        }

        btn.prop('disabled', true).text('保存中...');
        $.post(BLUEKING.config.paas_host() + 'engine/server/', payload, function (data) {
            btn.prop('disabled', false).text('保存');
            if (data.result) {
                closeModal();
                tipsOk(payload.server_id ? '保存成功' : '添加成功');
                setTimeout(function () { window.location.reload(); }, 600);
            } else {
                // 业务失败（如 IP 已存在）：必须在弹窗内常驻显示。
                // 原来只调 tips()，而 tips 是 art.dialog 3 秒自动消失，
                // 用户看到的就是「点保存 -> 页面闪一下 -> 什么都不发生」。
                showFormError(data.message || '保存失败');
            }
        }, 'json').fail(function (xhr) {
            btn.prop('disabled', false).text('保存');
            tips('保存失败' + describeHttpFailure(xhr));
        });
        return false;
    });

    // 编辑
    $('#user_env_table').on('click', '.env_edit_btn', function () {
        var row = $(this).closest('.env_record');
        resetForm();
        $('#f_server_id').val(row.data('server-id'));
        $('#f_host_type').val(row.data('host-type') || 'agent');
        $('#f_server_ip').val(row.data('ip'));
        $('#f_is_test_host').prop('checked', String(row.data('test-host')) === '1');
        $('#f_is_prod_host').prop('checked', String(row.data('prod-host')) === '1');
        $('#f_server_port').val(row.data('ip-port'));
        $('#f_app_port').val(row.data('app-port'));
        $('#f_ssh_port').val(row.data('ssh-port'));
        $('#f_ssh_user').val(row.data('ssh-user'));
        $('#f_auth_type').val(row.data('auth-type'));
        $('#f_data_root').val(row.data('data-root') || DEFAULT_DATA_ROOT);
        $('#f_k8s_api').val(row.data('k8s-api'));
        $('#f_k8s_namespace').val(row.data('k8s-namespace'));
        $('#f_info').val(row.data('info'));
        applyType(currentType());
        $('#host_modal_title').text('编辑主机');
        openModal();
        return false;
    });

    // 列表里「测试连接」（已保存主机）
    $('#user_env_table').on('click', '.env_test_btn', function () {
        var row = $(this).closest('.env_record');
        var serverId = row.data('server-id');
        var ip = row.data('ip');
        art.dialog({
            id: 'bktips', width: 460, icon: 'face-smile', lock: true,
            content: '正在连接 ' + ip + ' 检测环境，请稍候...'
        });
        $.post(BLUEKING.config.paas_host() + 'engine/server/test/', {server_id: serverId}, function (data) {
            art.dialog({id: 'bktips'}).close();
            if (data.result) {
                var detail = '';
                var list = (data.data && data.data.details) || [];
                for (var i = 0; i < list.length; i++) {
                    detail += '<div>' + list[i].item + '：' + list[i].value + '</div>';
                }
                art.dialog({
                    width: 480, icon: 'succeed', lock: true,
                    title: '连接测试通过',
                    content: '<div>' + (data.message || '') + '</div>' +
                             '<div style="margin-top:8px;color:#666;">' + detail + '</div>'
                });
                setTimeout(function () { window.location.reload(); }, 1500);
            } else {
                tips((data.message || '连接测试未通过'), 'error');
            }
        }, 'json');
    });

    // 启用
    $('#user_env_table').on('click', '.env_active_btn', function () {
        var row = $(this).closest('.env_record');
        var serverId = row.data('server-id');
        var ip = row.data('ip');
        art.dialog({
            id: 'bktips', width: 450, icon: 'face-smile', lock: true,
            content: '正在检测主机 ' + ip + ' 的可用性，请稍后....'
        });
        $.post(BLUEKING.config.paas_host() + 'engine/server/active/', {server_id: serverId}, function (data) {
            art.dialog({id: 'bktips'}).close();
            if (data.result) {
                tipsOk(data.message || '主机已启用');
                setTimeout(function () { window.location.reload(); }, 600);
            } else {
                art.dialog({id: 'bktips', width: 450, icon: 'error', lock: true, content: data.message}).time(3);
            }
        }, 'json');
        return false;
    });

    // 刷新
    $('#user_env_table').on('click', '.env_refresh_btn', function () {
        var row = $(this).closest('.env_record');
        var serverId = row.data('server-id');
        var ip = row.data('ip');
        art.dialog({
            id: 'bktips', width: 450, icon: 'face-smile', lock: true,
            content: '正在刷新主机 ' + ip + ' 的状态，请稍后....'
        });
        $.post(BLUEKING.config.paas_host() + 'engine/server/refresh/', {server_id: serverId}, function (data) {
            art.dialog({id: 'bktips'}).close();
            if (data.result) {
                tipsOk(data.message || '刷新成功');
                setTimeout(function () { window.location.reload(); }, 600);
            } else {
                art.dialog({id: 'bktips', width: 450, icon: 'error', lock: true, content: data.message});
            }
        }, 'json');
        return false;
    });

    // 删除
    $('#user_env_table').on('click', '.env_del_btn', function () {
        var row = $(this).closest('.env_record');
        var serverId = row.data('server-id');
        var ip = row.data('ip');
        var active = row.data('active');
        if (!serverId) {
            return false;
        }
        var content = "<div class='t_s14'>您确定删除该主机吗?<br>IP：" + ip + "</div>";
        var width = 340;
        if (active == '1') {
            width = 460;
            content += "<div style='color:red;margin-top:10px;font-size:14px;font-weight:bold;'>" +
                       "该主机已启用，删除后不能再在该机器上部署应用<br>请确认已下架相关应用后再删除</div>";
        }
        art.dialog({
            title: '删除确认',
            width: width,
            icon: 'question',
            lock: true,
            content: content,
            ok: function () {
                $.ajax({
                    url: BLUEKING.config.paas_host() + 'engine/server/' + serverId + '/',
                    type: 'DELETE',
                    success: function (data) {
                        if (data.result) {
                            tipsOk(data.message || '删除成功');
                            row.remove();
                        } else {
                            tips(data.message);
                        }
                    }
                });
            },
            cancel: function () {},
            okVal: '确认删除',
            cancelVal: '取消'
        });
        return false;
    });

    applyType('ssh');
    loadMeta(function () {
        if (!$('#f_server_id').val()) {
            $('#f_host_type').val(defaultType());
            applyType(currentType());
        }
    });
})();
