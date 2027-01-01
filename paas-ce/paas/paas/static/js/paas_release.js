/**
* Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
* Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
* Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
* http://opensource.org/licenses/MIT
* Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
*/
/*
 * app发布相关
 */
REL_MANAGER = (function(){
  return {
    // 是否为内置应用（脚本注册的官方 SaaS）：这类应用禁止在界面上部署/下架
    _is_builtin_app: function(){
      var flag = $('.deploy_block').data('builtin');
      return flag === 1 || flag === '1' || flag === true;
    },
    _block_builtin: function(){
      if (REL_MANAGER._is_builtin_app()){
        art.dialog({
          width: 380,
          icon: 'warning',
          lock: true,
          content: '该应用为内置应用，运行时由安装脚本以容器方式管理，不支持在界面上部署或下架。升级请使用 saas-ce-install.sh / opsany-ce-update.sh。'
        }).time(3);
        return true;
      }
      return false;
    },
    // 删除app
    app_del: function(obj, app_code){
      var app_del_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/delete/';
      art.dialog({
        title: "删除确认",
        width: 300,
        icon: 'question',
        lock: true,
        content: "<div class='t_s14'>删除会同时清除该应用<strong>测试与正式环境的容器、入口路由和全部配置</strong>，"
               + "且无法恢复。<br><br>确定删除应用“"+app_code+"”吗?</div>",
        ok: function(){
          art.dialog({id: 'bktips',width: 300,icon: 'warning', lock: true,content: '正在进行删除操作，请稍后...'});
          $.post(app_del_url, function(data){
            if(data.result){
              art.dialog({id: 'bktips'}).close();
              window.location.href = BLUEKING.config.paas_host() + 'app/list/';
            }else{
              art.dialog({
                id: 'bktips',
                title: "温馨提示",
                width: 340,
                icon: 'error',
                lock: true,
                content: data.message,
                ok: function(){},
                okVal: "关闭",
              });
            }
          }, 'json');
        },
        cancel: function(){},
        okVal: "确定",
        cancelVal: "取消"
      });
    },
    // 删除 SaaS 应用
    saas_app_del: function(obj, app_code){
      var app_del_url = BLUEKING.config.paas_host() + 'saas/'+app_code+'/delete/';
      art.dialog({
        title: "删除确认",
        width: 300,
        icon: 'question',
        lock: true,
        content: "<div class='t_s14'>删除会同时清除该应用<strong>测试与正式环境的容器、入口路由和全部配置</strong>，"
               + "且无法恢复。<br><br>确定删除应用“"+app_code+"”吗?</div>",
        ok: function(){
          art.dialog({id: 'bktips', width: 300,icon: 'warning', lock: true,content: '正在进行删除操作，请稍后...'});
          $.post(app_del_url, function(data){
            if(data.result){
              art.dialog({id: 'bktips'}).close();
              window.location.href = BLUEKING.config.paas_host() + 'saas/list/';
            }else{
              art.dialog({id: 'bktips'}).close();
              art.dialog({
                id: 'bktips',
                title: "温馨提示",
                width: 340,
                icon: 'error',
                lock: true,
                content: data.message,
                ok: function(){},
                okVal: "关闭",
              });
            }
          }, 'json');
        },
        cancel: function(){},
        okVal: "确定",
        cancelVal: "取消"
      });
    },
    // 4.1 容器类型主机：收集“构建方式”相关参数
    // PaaSAgent 场景下页面上没有这个表单块，返回空对象，请求参数与升级前一致。
    //
    // 🔴 两个表单（测试 / 正式）里各有一份 #build_mode，id 相同。
    // 不能用全局 $('#build_mode') —— 它会永远命中 DOM 里靠前的测试表单，
    // 于是「仅生产」时用户在生产表单选的值被忽略。这里按当前可见的表单取值。
    _deploy_options: function(){
      var $scope = $('.deploy_content div[n_form]:visible');
      if (!$scope.length){
        $scope = $(document);
      }
      var build_mode = $scope.find('#build_mode').val();
      if (!build_mode){
        return {};
      }
      var options = {build_mode: build_mode};
      if (build_mode === 'build'){
        // 分支只对「平台构建」有意义：从该分支拉代码再 build
        var branch = $.trim($scope.find('#deploy_branch').val());
        if (branch){ options.branch = branch; }
      }
      if (build_mode === 'image'){
        var image = $.trim($scope.find('#deploy_image').val());
        if (!image){
          art.dialog({id: 'bktips', width: 420, icon: 'error', lock: true,
                      content: '请填写要部署的镜像地址'}).time(2);
          return null;
        }
        options.image = image;
      } else if (build_mode === 'import'){
        var tar = $.trim($scope.find('#deploy_image_tar').val());
        if (!tar){
          art.dialog({id: 'bktips', width: 420, icon: 'error', lock: true,
                      content: '请填写镜像 tar 包在目标主机上的绝对路径，例如 /data/uploads/demo.tar'}).time(2);
          return null;
        }
        options.image_tar = tar;
      }
      return options;
    },

    // 部署页：按当前环境加载仓库分支，默认选中默认分支
    load_branches: function(){
      var $input = $('#deploy_branch');
      if (!$input.length){ return; }

      var formId = $('.deploy_content div[n_form]:visible').attr('id') || 'test_form';
      var mode = (formId === 'online_form') ? 'prod' : 'test';
      if ($input.data('loaded-for') === mode){ return; }
      $input.data('loaded-for', mode);

      var code = (typeof app_code !== 'undefined') ? app_code : '';
      if (!code){ return; }

      var url = BLUEKING.config.paas_host() + 'release/' + code + '/branches/?mode=' + mode;
      $.get(url, function(resp){
        var data = (resp && resp.data) || {};
        var branches = data.branches || [];
        var $list = $('#deploy_branch_list').empty();
        for (var i = 0; i < branches.length; i++){
          $list.append($('<option></option>').attr('value', branches[i]));
        }
        // 只在用户没手工改过时带默认值，避免覆盖已填内容
        if (!$input.val() || $input.data('autofilled')){
          if (data.default_branch){
            $input.val(data.default_branch);
            $input.data('autofilled', true);
          }
        }
        var $tip = $('#deploy_branch_tip');
        if (branches.length){
          $tip.text('已加载 ' + branches.length + ' 个分支，默认 ' + (data.default_branch || branches[0]));
        } else {
          $tip.text((resp && resp.message) ? resp.message : '未读取到分支，可手工填写');
        }
      }, 'json');
    },

    // app提测
    app_test: function(obj, app_code){
      if (REL_MANAGER._block_builtin()){
        return false;
      }
      //按钮灰掉
      if ($(obj).hasClass('btn-disabled')){
        return false;
      }

      //组装参数
      var is_use_celery = $("#is_use_celery").is(":checked") ? "checked" : "";
      var is_use_celery_beat = $("#is_use_celery_beat").is(":checked") ? "checked" : "";
      var form_data = {is_use_celery: is_use_celery,
                       is_use_celery_beat: is_use_celery_beat};
      var deploy_options = REL_MANAGER._deploy_options();
      if (deploy_options === null){
        return false;
      }
      $.extend(form_data, deploy_options);
      // 「测试 + 生产」：测试成功后由前端继续提交正式部署。
      // 不在这一步透传给后端，是为了让第二步仍然走完整的正式部署接口
      // （独立的事件、独立的操作记录、独立的状态流转），
      // 而不是在引擎里隐式串联 —— 任一步失败都只影响自己。
      window.OPSANY_CHAIN_ENV = (window.OPSANY_DEPLOY_ENV === 'both') ? 'prod' : '';
      var test_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/test/';
      // 提交测试部署任务
      REL_MANAGER._app_release_task(obj, app_code, test_url, form_data, 1);
    },

    // app上线
    // options.skip_confirm: 「测试 + 生产」链路自动提交时跳过二次确认
    //                       （用户在上一步选环境时已经确认过一次）
    // options.chain       : 标记本次是链路里的第二步，仅用于提示文案
    app_online: function(obj, app_code, options){
      if (REL_MANAGER._block_builtin()){
        return false;
      }
      //按钮灰掉
      if ($(obj).hasClass('btn-disabled')){
        return false;
      }

      options = options || {};

      var tips = $("#is_tips").attr('checked');
      var is_tips = tips ? '1' : '0';
      // 链路自动提交时页面上没有这两个字段（只加载了测试表单），
      // 用空串兜底，避免把 undefined 传成 null 落到发版记录里。
      var features = $('#features').val() || '';
      var bugs = $('#bugs').val() || '';

      //组装参数
      var deploy_options = REL_MANAGER._deploy_options();
      if (deploy_options === null){
        return false;
      }

      var submit = function(confirmed){
        var form_data = {
          'is_tips': is_tips,
          'features': features,
          'bugs': bugs,
          // env=prod 是「用户显式选择了生产」的标记：
          // 后端据此允许跳过「必须先提测」的门禁。
          'env': 'prod'
        };
        // 仅生产表单里的启用服务选项；「测试+生产」链路提交第二步时
        // 生产表单并未显示，不能携带空值覆盖测试阶段保存的触发器。
        if ($('#online_form').is(':visible')) {
          form_data.is_use_celery = $('#is_use_celery_online').is(':checked') ? 'checked' : '';
          form_data.is_use_celery_beat = $('#is_use_celery_beat_online').is(':checked') ? 'checked' : '';
        }
        if (confirmed){
          form_data.confirm_prod = 1;
        }
        $.extend(form_data, deploy_options);
        var online_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/online/';
        REL_MANAGER._app_release_task(obj, app_code, online_url, form_data, 2);
      };

      if (options.skip_confirm){
        submit(true);
        return;
      }

      art.dialog({
        title: '部署到生产环境',
        width: 440,
        icon: 'warning',
        lock: true,
        content: '即将把当前版本部署到<b>生产环境</b>，正在运行的正式实例会被替换。<br>'
               + '该操作不需要先经过测试环境，确认继续？',
        ok: function(){
          submit(true);
        },
        okVal: '确认部署',
        cancelVal: '取消',
        cancel: function(){
          window.OPSANY_CHAIN_ENV = '';
        }
      });
    },
    // app下架
    app_offline: function(obj, app_code){
      if (REL_MANAGER._block_builtin()){
        return false;
      }
      //获取表单信息
      var t_check = $("#t_check").attr('checked');
      var o_check = $("#o_check").attr('checked');
      $('#offline_form_error').html('').hide();

      //按钮灰掉
      if ($(obj).hasClass('btn-disabled')){
        return false;
      }

      if(!t_check && !o_check){
        $('#offline_form_error').text('请选择下架环境！').show();
        return false;
      }

      var mode = 'all';
      if(t_check && o_check){
        mode = 'all';
      }else if(t_check){
        mode = 'test';
      }else if(o_check){
        mode = 'prod';
      }
      var form_data = {'mode': mode};
      var offline_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/offline/';
      // 下架操作
      REL_MANAGER._app_release_task(obj, app_code, offline_url, form_data, 3);
    },

    /*
     * 操作任务
     * @param url: 访问的url
     * @param app_code: app编码
     * @param form_data: 参数
     * @param app_state: 1:上线部署，2：测试部署， 3：下架
     */
    _app_release_task: function(obj, app_code, url, form_data, app_state){
      if(app_state== 1){
        $('#release_msg_test').parent().parent().hide();
      }else if(app_state == 2){
        $('#release_msg_pro').parent().parent().hide();
      }else{
        $('#release_msg_offline').parent().parent().hide();
      }

      var tips_msg = '';

      var _env = '';
      if (app_state == 1) {
        _env = '测试部署';
      } else if (app_state == 2){
        _env = '正式部署';
      } else {
        _env = '下架';
      }
      tips_msg = '<div class="ml30"><span style="font-size: 16px;margin-left:30px;"><i class="icon-loading mr10"></i>正在提交' + _env + '请求，请稍后...</div>';

      // 部署流程图显示
      $("#release-flow-before").hide();
      $("#tips_info").html("");
      $("#tips_info").show();
      $("#deploy_input").hide();
      $("#release-flow-before").html(tips_msg);
      $("#release-flow-before").show();

      //部署请求操作
      $.post(url, {
        'form_data': JSON.stringify(form_data)
      },function(data){
        //部署任务提交失败
        if(!data.result){
          REL_MANAGER.back();
          // 第一步就失败了，「测试 + 生产」链路不能继续
          window.OPSANY_CHAIN_ENV = '';

          var _operate = '';
          if(app_state == 1){
            _operate = '测试部署';
          }else if(app_state == 2){
            _operate = '正式部署';
          }else{
            _operate = '下架';
          }
          // TODO: maybe show message here
          var msg_bk = "<p><span class='icon forbid'></span><strong class='fail'>" + _operate + "操作执行失败，错误详情：</strong></span>" +"<div class='streamline'> <pre>"+data.message+"</pre></div>";

          if(app_state == 1){
            $('#release_msg_test').html(msg_bk).parent().parent().show();
          }else if(app_state == 2){
            $('#release_msg_pro').html(msg_bk).parent().parent().show();
          }else{
            $('#release_msg_offline').html(msg_bk).parent().parent().show();
          }

          //显示部署操作按钮
          $('button[n_btn=deploy]').parent().find('span[n_m=run]').remove();
          $('button[n_btn=deploy]').show();
          if (!REL_MANAGER._is_builtin_app()){
            $('button[n_btn=deploy]').removeAttr("disabled");
          }
          // 显示SaaS部署操作按钮
          $('button[n_btn=saas_deploy]').removeAttr("disabled");
        }else if(data.result){
          // 轮询执行结果
          var event_id = data.event_id;
          REL_MANAGER._app_to_poll_task(obj, app_code, data, app_state, form_data);
        }
      }, 'json');
    },
    // 用户确认下架
    confirm_saas_app_offline: function(obj, app_code){
      art.dialog({
            title: "温馨提示",
            width: 340,
            icon: 'warning',
            lock: true,
            content: "<span>您确认下架该应用吗?<br><br>下架后用户将无法访问该应用<br>但应用的数据库依然保留</span>",
            ok: function(){
              var form_data = {'mode': 'prod'};
              var offline_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/offline/';
              $(obj).attr({"disabled":"disabled"});
              REL_MANAGER._app_release_task(obj, app_code, offline_url, form_data, 3);
            },
            okVal: "确认",
            cancelVal: "取消",
            cancel:function(){}
      });
    },
    // 用户确认是否重新部署
    confirm_saas_app_online: function(obj, app_code, saas_app_version_id, app_state){
      // 新创建应用（app_state为空）、state为 0（开发中）、1（已下架）不提示用户,直接部署
      if(!app_state || app_state=='0' || app_state == '1'){
        REL_MANAGER.saas_app_online(obj, app_code, saas_app_version_id);
      }else{
        var cur_file = $('.import-file-name').text();
        var online_file = $('.import-file-name').attr('online_file');
        art.dialog({
            title: "温馨提示",
            width: 400,
            icon: 'warning',
            lock: true,
            content: "<span>您确认重新部署该应用吗?<br><br>线上运行版本："+online_file+"<br>您要部署的版本："+cur_file+"</span>",
            ok: function(){
              REL_MANAGER.saas_app_online(obj, app_code, saas_app_version_id);
            },
            okVal: "确认",
            cancelVal: "取消",
            cancel:function(){}
        });
      }
    },
    // 部署saas 应用
    saas_app_online: function(obj, app_code, saas_app_version_id){
      //按钮灰掉
      $(obj).attr({"disabled":"disabled"})
      var saaa_online_url = BLUEKING.config.paas_host() + 'saas/'+app_code+'/release/online/'+saas_app_version_id+'/';

      tips_msg = '<div class="ml30"><span style="font-size: 16px;margin-left:30px;"><i class="icon-loading mr10"></i>正在提交部署请求，请稍后...</div>';

      // 部署流程图显示
      $("#release-flow-before").hide();
      $("#tips_info").html("");
      $("#tips_info").show();
      $("#deploy_input").hide();
      $("#release-flow-before").html(tips_msg);
      $("#release-flow-before").show();
      $('#release_msg_pro').parent().parent().hide();
      //部署请求操作
      $.post(saaa_online_url, function(data){
        //部署任务提交失败
        if(!data.result){
          REL_MANAGER.back();

          var msg_bk = "<p><span class='icon forbid'></span><strong class='fail'>部署操作执行失败，错误详情：</strong></span>" +"<div class='streamline'> <pre>"+data.message+"</pre></div>";
          $('#release_msg_pro').html(msg_bk).parent().parent().show();
          //显示部署操作按钮
          $('#saas_app_online').removeAttr("disabled");
        }else if(data.result){
          // 轮询执行结果
          var event_id = data.event_id;
          var app_code = data.app_code;
          REL_MANAGER._app_to_poll_task(obj, app_code, data, 2, {});
        }
      }, 'json');
    },
    /*
     * 任务轮询
     * @param app_code: app编码
     * @param data_operate: 操作数据
     * @param operate_type: 操作类型
     * @param app_state: app操作状态，0：删除，1：提测，2：上线，3：下架
     */
    _app_to_poll_task: function(obj, app_code, data_operate, app_state, form_data){
      var poll_url = '';

      poll_url = BLUEKING.config.paas_host() + 'release/'+app_code+'/task/';
      // 获取提测轮询任务数据
      $.get(poll_url, {
        'event_id': data_operate.event_id,
        'app_state': app_state
      }, function(resp){

        data = resp.data
        html_data = data.html;

        // 展示过程流程图
        // $("#release-flow").html(data.data);
        $("#release-flow").html(html_data);
        if($("#release-flow-before").is(":hidden") === false){
          $("#release-flow-before").hide();
        }
        if($("#release-flow").is(":hidden")){
          $("#release-flow").show();
        }

        if(data.status === 0){ //失败
          REL_MANAGER._app_operate_fail(obj, app_code, data, app_state, form_data);
        }else if(data.status == 1){//成功
          REL_MANAGER._app_operate_success(obj, app_code, data, app_state, form_data);
        }else{//轮询
          window.setTimeout(function(){REL_MANAGER._app_to_poll_task(obj, app_code, data_operate, app_state, form_data)}, 2*1000);
        }
      }, 'json');
    },

    /*
     * 执行失败
     */
    _app_operate_fail: function(obj, app_code, data, app_state, form_data){
      // 暂时不需要这个效果
      // var msg_bk = '';
      // console.log(app_state);
      // if(app_state == 1){
        // msg_bk = "<div class='mt5' style='font-size:14px;padding:5px;background-color:#FFF;;font-family:Microsoft YaHei'><span class='icon forbid'></span>测试部署操作执行失败，请查看详细错误信息：<br/></div>";
      // }else if(app_state == 2){
        // msg_bk = "<div class='mt5' style='font-size:14px;padding:5px;background-color:#FFF;;font-family:Microsoft YaHei'><span class='icon forbid'></span>上线部署操作执行失败，请查看详细错误信息：<br/></div>";
      // }else{
        // msg_bk = "<pre class='mt5' style='font-size:14px;padding:5px;background-color:#FFF;;font-family:Microsoft YaHei'><span class='icon forbid'></span>下架操作执行失败，请查看详细错误信息：<br/>"+data.message+"</pre>";
      // }
      // $('.appstate').html('');
      // $('button[n_btn=deploy]').removeClass('disabled');
      // $("#tips_info").html(msg_bk);
      // SaaS应用部署失败，可重新操作
      $('button[n_btn=saas_deploy]').removeClass('disabled');
      $('button[n_btn=saas_deploy]').removeAttr('disabled');
    },

    /*
     * 执行成功
     * @param app_code: app编码
     * @param data: 返回数据
     * @param app_state: 操作状态,1： 测试，2：上线
     * @param form_data: 表单数据
     */
    _app_operate_success: function(obj, app_code, data, app_state, form_data){
      $("#deploy_apply div[apply]").hide();
      $('#error_dev').html('');
      $('#app_del').remove();

      REL_MANAGER.refresh_app_state(obj, app_state, data, form_data);
      //刷新快捷入口信息
      BASE_APP.refresh_app_status(app_code);

      // 特性信息填写
      $('textarea[name=features], textarea[name=bugs]').val('');
      $('#is_tips').removeAttr('checked');

      //提测操作成功提示
      $('.appstate').html('');
      if (!REL_MANAGER._is_builtin_app()){
        $('button[n_btn=deploy]').removeClass('disabled');
        $('button[n_btn=deploy]').removeAttr('disabled');
      }

      //其他操作状态修改
      if(app_state == 1){ //测试
        // 没有正式服务器时不要点亮「仅生产」，否则点了只会在提交时才报错
        if (window.OPSANY_HAS_PROD_HOST !== 0) {
          REL_MANAGER._modify_online_state('show');
        }
        // 下架操作打开
        REL_MANAGER._modify_offline_state('show');

        // 「测试 + 生产」：测试成功后自动继续正式部署。
        // 第二步走完整的正式部署接口，失败只影响正式环境，测试环境保持已部署。
        if (window.OPSANY_CHAIN_ENV === 'prod') {
          window.OPSANY_CHAIN_ENV = '';
          REL_MANAGER.back();
          REL_MANAGER.app_online(null, app_code, {skip_confirm: true, chain: true});
          return;
        }
      } else if(app_state == 2){//上线

        // 生产部署成功后不再把「仅生产」置灰：直接更新生产是常态操作，
        // 只有「进行中」状态才需要阻止并发。
        $('#online_form_error').hide();
        REL_MANAGER._modify_offline_state('show');

      } else {//下架
        // 下架成功切换按钮和选项状态
        var mode = form_data.mode;
        var t_check = $("#t_check");
        var o_check = $("#o_check");
        if (mode == 'all') {
          t_check.attr("checked", false);
          t_check.attr("disabled", true);

          o_check.attr("checked", false);
          o_check.attr("disabled", true);

        } else if (mode == 'test') {
          t_check.attr("checked", false);
          t_check.attr("disabled", true);

        } else if (mode == 'prod') {
          o_check.attr("checked", false);
          o_check.attr("disabled", true);
        }
        if (t_check.attr("disabled") && o_check.attr("disabled")) {
          $(obj).addClass('btn-disabled');
          REL_MANAGER._modify_offline_state('hide');
        }

        if(mode == 'all' || mode == 'prod'){
          // 生产下架后仍允许再次部署生产（环境选择是独立入口，不再依赖流程状态）
          $('#online_form_error').hide();
        }else{
          //测试环境下架 可以进行正式部署
        }

      }
    },

    _modify_online_state: function(state, is_show_tab, msg){
      //上线状态栏关闭
      if(state == 'hide'){
        if(!is_show_tab){
          $('#deploy_tab li[data-id=online_form]').addClass('disabled_status');
          $('#deploy_tab li[data-id=online_form] span').show();
          $('#deploy_tab li[data-id=online_form] a').attr('title', '请重新测试部署后，再进行正式部署！');
        }
        //上线操作按钮禁止
        $("#app_online, #create_new_ver").addClass('disabled');
        $("#app_online").removeAttr('id');
        $("#create_new_ver").removeAttr('id');
        $("#online_form_error").html(msg).show();
      }else if(state == 'show'){
        $('#deploy_tab li[data-id=online_form]').removeClass('disabled_status');
        $('#deploy_tab li[data-id=online_form] a').removeAttr('title');
        $('#deploy_tab li[data-id=online_form] span').hide();
      }
    },

    _modify_offline_state: function(state){
      //下架栏操作打开
      if (state == 'show'){
        $('#deploy_tab li[data-id=offline_form]').removeClass('disabled_status');
        $('#deploy_tab li[data-id=offline_form] a').removeAttr('title');
        $('#deploy_tab li[data-id=offline_form] span').hide();
      } else if (state == 'hide') {
        $('#deploy_tab li[data-id=offline_form]').addClass('disabled_status');
        $('#deploy_tab li[data-id=offline_form] a').attr('title', '请测试部署后，再进行正式部署');
        $('#deploy_tab li[data-id=offline_form] span').show();
      }
    },

    //修改app的环境状态
    refresh_app_state: function(obj, app_state, data, form_data){
      if (app_state == 1){
        $('#test_state').html(
          '<a href="'+data.app_test_url+'" target="_blank">' +'<span aria-hidden="true" class="glyphicon glyphicon-chevron-right"></span>马上访问' +'</a>'
        );
        $('span[name_state=test]').text('正在运行').removeClass('status_normal').addClass('status_success');
      }else if(app_state == 2){
        $('#pro_state').html(
          '<a href="'+data.app_prod_url+'" target="_blank">' +'<span aria-hidden="true" class="glyphicon glyphicon-chevron-right"></span>马上访问' +'</a>'
        );
        $('span[name_state=pro]').text('正在运行').removeClass('status_normal').addClass('status_success');
      }else{
        var env = form_data.mode;
        var _prod_state_html = '<span class="glyphicon glyphicon-chevron-right ml40" style="color:#999;" data-toggle="tooltip" data-placement="right" title="应用未进行上线部署或者已经下架，访问入口关闭！"></span>' +'马上访问';
        var _test_state_html = '<span class="glyphicon glyphicon-chevron-right ml40" style="color:#999;" data-toggle="tooltip" data-placement="right" title="应用未进行测试部署或者已经下架，访问入口关闭！"></span>' +'马上访问';
        if (env == 'test' || env == 'all'){
          $('#test_state').html(_test_state_html);
          $('span[name_state=test]').text('已下架').removeClass('status_success').addClass('status_normal');
        }
        if (env == 'prod' || env == 'all'){
          $('#pro_state').html(_prod_state_html);
          $('span[name_state=pro]').text('已下架').removeClass('status_success').addClass('status_normal');
        }
      }
    },

    back: function() {
      $("#release-flow-before").hide();
      $("#release-flow").hide();
      $("#detail_log").hide();
      $("#detail_button").hide();
      $("#detail_click").html("点击查看详情");
      $("#tips_info").hide();
      $("#deploy_input").show();
    },
    // 返回到SaaS应用列表页面
    back_saas: function(){
      window.location.href = BLUEKING.config.paas_host() + 'saas/list/';
    },
    get_app_release_detail: function() {
      if($("#detail_log").is(":hidden")){
        $("#detail_log").show();
        var scrollTop = $("#detail_info")[0].scrollHeight;
        $("#detail_info").scrollTop(scrollTop);
        $("#detail_click").html("点击隐藏详情");
      }else{
        $("#detail_log").hide();
        $("#detail_click").html("点击查看详情");
      }
    },

    // 发布部署 - 部署操作tab, 更新
    refresh_roll: function(app_code, app_state, msg_id, show_tip, type) {
      var url = BLUEKING.config.paas_host() + 'release/'+app_code+'/record/last_release/';

      $.get(url,{},function(resp){
        if(resp.result){
          // $(msg_id).parent().parent().hide();
          // var tips_msg = "<span n_m='run' class='mr5'><i class='icon-loading mr5'></i>正在执行" + show_tip + "部署操作，请稍候...</span>";
          // //隐藏部署按钮，显示正在执行状态
          // $('button[n_btn=deploy]').parent().append(tips_msg);
          // $('button[n_btn=deploy]').hide();

          data = resp.data;
          // get flow div show
          REL_MANAGER._app_to_poll_task(null, app_code, data, type, {});
        }
      }, 'json');
    },

    // 发布部署 - 部署操作的tab展示
    deploy_tab_show: function(obj, first_load, app_code, app_state, msg_id, show_tip, type, static_url) {
      var first = first_load;
      if(obj.hasClass('disabled_status')){
        //不做处理
      }else{
        var formId = obj.attr('data-id');
        var url = BLUEKING.config.paas_host() + 'release/' + app_code +'/deploy_page/'+formId+'/';
        $('#' + formId).html('<div style="text-align: center;margin-top:50px;opacity:0.2;filter:alpha(opacity=20);"><img src="' + static_url + 'img/base/icon32_loading_light1e5b3a.gif"></div>');
        $.get(url, function(data){
          $('#' + formId).html(data);
          // 表单注入后再拉分支列表（列表依赖当前环境的主机）
          if (REL_MANAGER.load_branches) { REL_MANAGER.load_branches(); }

          if (app_state == 8 || app_state == 9 || app_state == 10) {
            if(first){
              // NOTE: hidden here
              $("#release-flow-before").hide();
              $("#tips_info").html("");
              // $("#tips_info").show();
              $("#deploy_input").hide();
              // $("#release-flow-before").show();

              REL_MANAGER.refresh_roll(app_code, app_state, msg_id, show_tip, type);
            }
          }

        });

        $('#deploy_tab').find('.active').removeClass('active');
        obj.addClass('active');

        $('.deploy_content').find('div[n_form]').hide();
        $('#' + formId).show();
      }
      return first;
    },

    // 版本记录搜索
    search_app_record: function(app_code, operate_id){
      var url = BLUEKING.config.paas_host() + 'release/' + app_code + '/record/list/'+operate_id+'/';
      $.get(url, function(data){
        $('#record_list').html(data);
      });
    },


    // 发布记录 - 点击展示详情
    pub_record_show: function(obj){
      var tr_obj = obj.next('tr');
      if (tr_obj.attr('class') == 'detail'){
        // 显示、隐藏组件内容
        var is_hiden = $(tr_obj).is(":hidden");
        var icon_obj = obj.find('i');
        if(is_hiden){
          obj.next('tr').css('display', '');
          icon_obj.removeClass("glyphicon-chevron-down").addClass("glyphicon-chevron-up");
        }else{
          obj.next('tr').css('display', 'none');
          icon_obj.removeClass("glyphicon-chevron-up").addClass("glyphicon-chevron-down");
        }
      }
    },

    // 查询未完成任务的状态, 更新数据库
    check_unfinished_task: function(app_code) {
      var url = BLUEKING.config.paas_host() + 'release/' + app_code + '/task/unfinished/';
      $.get(url, function(data){
      });
    },


    // 使用/取消celery/celery_beat
    check_use_celery: function(is_checked, mode) {
			var online = mode === 'online';
			var celerySel = online ? '#is_use_celery_online' : '#is_use_celery';
			var beatSel = online ? '#is_use_celery_beat_online' : '#is_use_celery_beat';
			if(!is_checked){
				//提示
				art.dialog({
							    title: "温馨提示",
							    width: 340,
							    icon: 'warning',
							    lock: true,
							    content: "<font style='color:red;'>您确认该应用没有使用celery吗？取消celery部署后，应用相关celery功能将不能使用！</font>",
							    ok: function(){
							    	$(beatSel).prop('checked', false);
							    },
							    okVal: "确认",
							    cancelVal: "关闭",
							    cancel:function(){
							    	$(celerySel).prop('checked', true);
							    }
							});
			}
    },

    check_use_celery_beat: function(is_checked, mode) {
			var online = mode === 'online';
			var celerySel = online ? '#is_use_celery_online' : '#is_use_celery';
			var beatSel = online ? '#is_use_celery_beat_online' : '#is_use_celery_beat';
			if(is_checked){
				$(celerySel).prop('checked', true);
			}else{
				art.dialog({
							    title: "温馨提示",
							    width: 340,
							    icon: 'warning',
							    lock: true,
							    content: "<font style='color:red;'>取消“周期性任务”部署，已有周期性任务执行将会失效！您确认取消“周期性任务”部署吗？</font>",
							    ok: function(){},
							    okVal: "确认",
							    cancelVal: "关闭",
							    cancel:function(){
							    	$(beatSel).prop('checked', true);
							    }
							});
			}
    }

  };
})();
