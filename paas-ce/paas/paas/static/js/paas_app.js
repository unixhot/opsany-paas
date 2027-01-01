/**
* Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
* Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
* Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
* http://opensource.org/licenses/MIT
* Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
*/
/*
 * 应用 创建展示相关
 */
// 取多语言文案（由 base.html 注入 window.I18N），取不到时回落中文
function paas_t(key, fallback){
    if (window.I18N && window.I18N[key]) {
        return window.I18N[key];
    }
    return fallback;
}

// 用户中心相关
APP_PROFILE = (function(){
    return{
        // 修改用户密码
        change_password:function(){
            $('.error_tip').hide();
            $(".password_input").val('');
            $("#password_tip").text('');
            art.dialog({
                id: "bktips",
                title: paas_t("reset_password", "重置密码"),
                lock: true,
                width: 500,
                content: $("#change_password_div").get(0),
                cancelVal: paas_t("cancel", "取消"),
                cancel: function(){
                },
                okVal: paas_t("reset_password", "重置密码"),
                ok: function(){
                    var flag = true;
                    $('.error_tip').hide();
                    $("#pattern_tip").css('color', 'black');
                    $(".password_input").each(function(){
                        var curl_val = $.trim($(this).val());
                        if(!curl_val){
                            $(this).next('.error_tip').show();
                            $(this).focus();
                            flag = false;
                            return false;
                        }
                        // 第一个密码需要验证格式
                        if (!curl_val.match(/^(?=.*\d)(?=.*[a-z])(?=.*[A-Z])[A-Za-z0-9!@#\$%\^\*\(\)-_\+=]{8,20}$/) && $(this).attr('name')=='password1'){
                            $("#pattern_tip").css('color', 'red');
                            $(this).focus();
                            flag = false;
                            return false;
                        }
                    });
                    if(!flag){
                        return false;
                    }
                    var old_password = $.trim($("#id_old_password").val());
                    var password1 = $.trim($("#id_password1").val().trim());
                    var password2 = $.trim($("#id_password2").val().trim());
                    if(password1 != password2){
                        $("#password_tip").text(paas_t("password_not_match", "两次输入的新密码不一致"));
                        flag = false;
                    }
                    if(!flag){
                        return false;
                    }else{
                        var url = BLUEKING.config.paas_host() + 'accounts/user/password/';
                        var post_flag = true;
                        $.ajax({
                            type: 'POST',
                            url: url,
                            data: {
                                        'old_password':old_password,
                                        'new_password1':password1,
                                        'new_password2':password2,
                                      },
                            success: function(data){
                               if(data.result){
                                  //art.dialog({id: 'bktips'}).close();
                              }else{
                                  $("#password_tip").text(data.message);
                                  post_flag = false;
                              }
                            },
                            dataType: 'json',
                            async: false,
                        });
                        // 出错则不关闭当前对话框
                        if(!post_flag){
                          return false;
                        }else{
                          art.dialog({width: 300,icon: 'succeed',lock: true,content: paas_t("password_reset_ok", "密码重置成功")}).time(1);
                          // logout
                          window.location.href = "/accounts/logout/";
                      }
                    }
                }
            });
        },
        // 修改个人信息
        show_modify_user: function(){
          var url = BLUEKING.config.paas_host() + 'accounts/user/info/';
          $.get(url, {}, function(data){
              art.dialog({
                id: "bktips",
                title: paas_t("modify_user_info", "修改个人信息"),
                lock: true,
                width: 500,
                content: data
              });
          })
        },
        // 保存用户信息
        modify_user_info: function(){
          var chname = $.trim($("#chname").val());
          if (!chname.match(/^[\u4e00-\u9fa5a-zA-Z0-9_]{1,16}$/)){
              $("#error_tip").text(paas_t("invalid_chname", "中文名只能包含数字、字母、中文汉字、下划线，长度在1-16个字符"));
              $('#chname').focus();
              return false;
          }
          var phone = $.trim($("#phone").val());
          if (!phone.match(/^\d{11}$/)){
              $("#error_tip").text(paas_t("invalid_phone", "仅支持中国大陆手机号码（11位数字）"))
              $('#phone').focus();
              return false;
          }
          var email = $.trim($("#email").val());
          if (!email.match(/^[A-Za-z0-9]+([-_.][A-Za-z0-9]+)*@([A-Za-z0-9]+[-.])+[A-Za-z0-9]{2,5}$/)){
              $("#error_tip").text(paas_t("invalid_email", "请输入正确的邮箱格式"))
              $('#email').focus();
              return false;
          }
          var url = site_url + 'accounts/user/info/';
          $.post(url,{
            chname: chname,
            phone: phone,
            email: email
          },function(data){
            if(data.result){
              art.dialog({id: 'bktips'}).close();
              art.dialog({
                id: 'bktips',
                width: 300,
                icon: 'succeed',
                lock: true,
                content: paas_t("modify_user_info_ok", "用户信息修改成功")
              })
              setTimeout(window.location.reload(),1000);
            }else{
              $("#error_tip").text(data.message)
            }
          }, 'json')
        },
        // 取消编辑
        cancel_edit: function(){
          art.dialog({id: 'bktips'}).close();
        }
    }
})(),
// 我的应用页面相关
APP_LIST = (function(){
    return{
        // 查询列表分页的回调方法
        _callback_fun:function(){
          var total_app = $('#table_app thead').attr('total_app'); //获取app总数
          $("#total_app").text(total_app);
          if(typeof(total_app) != "undefined"){
            if(parseInt(total_app)==0){
              $("#page").hide();        //app个数为0时隐藏分页条
              $("#app_num_div").hide();
              $("#app_num").text(total_app);
            }else{
              $("#page").show();        //app个数为0时显示分页条
              $("#app_num_div").show();
              $("#app_num").text(total_app);
            }
          }
        },
        // 查询App列表
        // note:需要在之前引用 pagination.js 文件
        search_app:function(){
          var keyword = $.trim($("#search_app").val());
          // check keyword
          if (keyword.indexOf('&') != -1) {
            art.dialog({id: 'bktips',width: 300,icon: 'warning',lock: true,content: '错误的搜索参数! 参数中不能包含符号[&]'});
            return
          }

          //获取当前tabid
          var status = $('#status').val();
          var hide_offline = $('#set_hide_offline').val();
          //分页请求
          var opt={
            url:BLUEKING.config.paas_host() +'app/list/query/?keyword='+keyword+'&'+'hide_offline='+hide_offline+'&',
            items_per_page:8,
            current_page:1,
            callback:APP_LIST._callback_fun,
            table_obj:'#table_app'
          };
          $("#pagination_id").pagination(opt);
        },
        // 查询按钮
        // 清空搜索条件
        clear_search_input:function(){
          $('#search_app').val('');
          $("#close_span").css('display', 'none');
          $('#j_display_all_app').click();
        }
    }
})(),
// 应用创建
APP_CREATE = (function(){
    return{
        _check_app_code:function(){
          var re_code = false;
          $.ajax({
            type: 'GET',
            url: BLUEKING.config.paas_host() +'app/check/app_code/',
            data: {app_code: $.trim($('#code').val())},
            success: function(d){
              if(d.result){
                re_code = true
              }else{
                $('#tip_code').html(d.message);
                re_code = false;
              }
            },
            dataType: 'json',
            async: false,
          });
          return re_code;
        },
        _check_app_name:function(){
          var re_name = false;
          var operation = $("#name").attr('operation');
          if(operation == 'modify'){
              var old_name = $.trim($('#name').val());
          }else{
              var old_name = '';
          }

          $.ajax({
            type: 'GET',
            url: BLUEKING.config.paas_host() +'app/check/app_name/',
            data: {'name': $.trim($('#name').val()), 'old_name': old_name},
            success: function(d){
              if(d.result){
                re_name = true
              }else{
                $('#tip_name').html(d.message);
                re_name = false;
              }
            },
            dataType: 'json',
            async: false,
          });

          return re_name;
        },
        check_app_code:function(is_focus){
         var flag = true;
         if($.trim($("#code").val()) == ''){
            $('#tip_code').html('请填写应用 ID');
            flag = false;
          }else{
            var return_re = APP_CREATE._check_app_code();
            flag = return_re;
            if(return_re){
              $('#tip_code').html('');
            }
          }
          if(!flag && is_focus==1){
            $("#code").focus();
          }
          return flag;
        },
        check_app_name:function(is_focus){
          var flag = true;
          if($.trim($("#name").val()) == ''){
            $('#tip_name').html('请填写应用名称');
            flag = false;
          }else{
            var return_re = APP_CREATE._check_app_name();
            flag = return_re;
            if(return_re){
              $('#tip_name').html('');
            }
          }
          if(!flag && is_focus==1){
            $("#name").focus();
          }
          return flag;
        },
        check_introduction:function(is_focus){
          var flag = true;
          if($.trim($("#introduction").val()) == ''){
            $('#tip_introduction').html('请填写应用简介');
            flag = false;
          }else if(UTILS.chkstrlen($.trim($('#introduction').val())) > 30){
            $('#tip_introduction').html('长度不能超过30个字符');
            flag = false;
          }else{
            $('#tip_introduction').html('');
          }
          if(!flag && is_focus==1){
            $("#introduction").focus();
          }
          return flag;
        },
        check_developer:function(is_focus){
          var flag = true;
          if($.trim($("#developer").val()) == ''){
            $('#tip_developer').html('请填写开发负责人');
            flag = false;
          }else{
              $('#tip_developer').html('');
          }
          if(!flag && is_focus==1){
            $("#developer").select2("open");
          }
          return flag;
        },
        check_vcs_url:function(is_focus){
          var flag = true;
          var vcs_url = $.trim($("#vcs_url").val());

          var vcs_type = $("input[name='vcs_type']:checked").val();
          if(!vcs_type){
            vcs_type = $("#vcs_type_id").val();
          }
          if(vcs_type == '0'){
            // git 还支持 SSH 的两种写法：ssh://git@host/path 与 git@host:path
            var url_pattern = /(https?|git|ssh):\/\//i;
          }else{
            var url_pattern = new RegExp("(http[s]{0,1}|svn)://", "i");
          }

          if( vcs_url === '' || vcs_url.match(url_pattern) || /^[\w.+-]+@[\w.-]+:/.test(vcs_url) ){
              $("#tip_vcs_url").html('');
          }else{
              $("#tip_vcs_url").html('请填写正确的仓库地址');
              flag = false;
          }
          if(!flag && is_focus==1){
            $("#vcs_url").focus();
          }
          return flag;
        },
        check_vcs_username:function(is_focus){
          var flag = true;
          var vcs_username = $.trim($("#vcs_username").val());

          $("#tip_vcs_username").html('');
          flag = true;

          return flag;
        },
        check_vcs_password:function(is_focus){
          var flag = true;
          var vcs_password = $.trim($("#vcs_password").val());

          $("#tip_vcs_password").html('');
          flag = true;
          return flag;
        },
        // 认证方式与地址必须自洽：SSH 地址只能配私钥，且私钥不能为空
        check_vcs_auth:function(){
          var url = $.trim($("#vcs_url").val());
          var auth = $("input[name='vcs_auth_type']:checked").val() || 'password';
          var is_ssh = /^ssh:\/\//i.test(url) || /^[\w.+-]+@[\w.-]+:/.test(url);

          if (is_ssh && (auth !== 'key' || !$.trim($("#vcs_private_key").val()))){
            $("#tip_vcs_url").html('SSH 地址需要使用私钥认证，请粘贴私钥');
            $("#vcs_url").focus();
            return false;
          }
          if (auth === 'key' && !$.trim($("#vcs_private_key").val())){
            $("#tip_vcs_url").html('请粘贴 SSH 私钥');
            $("#vcs_private_key").focus();
            return false;
          }
          return true;
        },
        check_app_tags:function(){
            var flag = true;

            $("#tip_vcs_password").html('');
            flag = true;
            return flag;
        },
        check_db_host:function(){
          var flag = true;
          var db_host = $.trim($("#db_host").val());
          if(!db_host){
              $("#tip_db_host").html('请填写HOST');
              flag = false;
          }else{
              $("#tip_db_host").html('');
          }
          return flag;
        },
        check_db_port:function(){
          var flag = true;
          var db_port = $.trim($("#db_port").val());
          if(!UTILS.isInt(db_port)){
              $("#tip_db_port").html('请填写端口，必须为数字');
              flag = false;
          }else{
              $("#tip_db_port").html('');
          }
          return flag;
        },
        check_db_username:function(){
          var flag = true;
          var db_username = $.trim($("#db_username").val());
          if(!db_username){
              $("#tip_db_username").html('请填写数据库用户名');
              flag = false;
          }else{
              $("#tip_db_username").html('');
          }
          return flag;
        },
        // 代码仓库类型切换时的提示
        _change_vcs_type:function(){
          var type = $(this).val();
          if(type=='0'){
            // 仓库地址只有两种协议：HTTP(S) 与 SSH（git:// 是 Git 匿名协议，不在这里推荐）
            $("#vcs_url_help").text('两种地址：https://host/group/repo.git（账号密码 / 访问令牌）或 git@host:group/repo.git（SSH 私钥）');
            $("#vcs_type_help").html('通过Git方式获取应用代码');
            $("#cur_protocol").val('');
            $("#vcs_text").text('Git');
          }else{
            $("#vcs_url_help").html('支持以下协议：http(s)://, svn://<br>请确保 <code>requirements.txt</code> 文件在该目录下');
            $("#vcs_type_help").html('通过SVN方式获取应用代码');
            $("#cur_protocol").val('svn://');
            $("#vcs_text").text('SVN');
            // SVN 只用账号密码，没有私钥这条链路
            $('input[name=vcs_auth_type][value=password]').prop('checked', true);
            if (typeof opsanyApplyVcsAuth === 'function'){ opsanyApplyVcsAuth(); }
          }
        },
        // 提交数据前验证表单
        validate_form:function(){
          $(".tips").text('');
          if(!APP_CREATE._validate_all()){
            return false;
          }
          $('button').attr('disabled', 'disabled');
          art.dialog({id: 'bktips',width: 300,icon: 'warning',lock: true,content: '正在创建应用，请稍后...'});
          return true;
        },
        // 逐项校验，任一不通过返回 false
        _validate_all:function(){
          var flag = false;
          flag = APP_CREATE.check_app_code(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_app_name(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_introduction(1);
          if(!flag){return false;}

          flag = APP_CREATE.check_developer(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_vcs_url(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_vcs_username(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_vcs_password(1);
          if(!flag){return false;}
          flag = APP_CREATE.check_vcs_auth();
          if(!flag){return false;}
          return true;
        },
        // 取多语言文案（由 base.html 注入 window.I18N）
        _t:function(key, fallback){
          return paas_t(key, fallback);
        },
        // 我的应用 -> 右上角「创建应用」：弹窗形式创建应用
        // 表单模板放在 <script type="text/template"> 里，每次打开重新注入，避免残留 select2 实例和重复 ID
        open_create_dialog:function(){
          if($('#create_app_dialog').length){   // 已经打开了
            return false;
          }
          var tpl = $("#create_app_tpl").html();
          if(!tpl){
            return false;
          }
          art.dialog({
            id: "create_app_dialog",
            title: APP_CREATE._t("create_app_title", "创建应用"),
            lock: true,
            width: 800,
            content: tpl,
            fixed: true
          });
          APP_CREATE._init_dialog_form();
          return false;
        },
        // 负责人下拉：用户列表要跨服务调 login 拉全量，放在页面渲染里会让整页白等，
        // 所以只在模板里预置当前用户，其余的在表单出现后再异步补上。
        _fill_developers:function($sel){
          if(!$sel || !$sel.length){
            return;
          }
          $.ajax({
            type: 'GET',
            url: BLUEKING.config.paas_host() + 'app/users/',
            dataType: 'json',
            success: function(resp){
              var users = (resp && resp.data) || [];
              if(!users.length){
                return;
              }
              var exists = {};
              $sel.find('option').each(function(){ exists[$(this).val()] = true; });
              for(var i = 0; i < users.length; i++){
                var name = users[i];
                if(!name || exists[name]){
                  continue;
                }
                $sel.append(new Option(name, name));
              }
              // select2 已经初始化过，追加 option 后要通知它重绘
              $sel.trigger('change');
            }
          });
        },
        // 弹窗打开后绑定表单事件（元素是新注入的，需要重新绑定）
        _init_dialog_form:function(){
          var $dlg = $('#create_app_dialog');
          var $sel = $dlg.find('#developer_select');
          $sel.select2({placeholder: APP_CREATE._t("owner_placeholder", "负责人，可选多个"), width: "500px"});
          $sel.on("change", function(e){
            // select2 触发时带 e.val；我们自己 trigger('change') 时没有 e.val，
            // 回退到读 select 本身，避免把 #developer 清空
            var vals = e.val || $sel.val() || [];
            $("#developer").val([].concat(vals).join(';'));
          });
          APP_CREATE._fill_developers($sel);
          $dlg.find("input[name='code']").on('blur', APP_CREATE.check_app_code);
          $dlg.find("input[name='name']").on('blur', APP_CREATE.check_app_name);
          $dlg.find("input[name='introduction']").on('blur', APP_CREATE.check_introduction);
          $dlg.find("input[name='vcs_url']").on('blur', APP_CREATE.check_vcs_url);
          $dlg.find("input[name='vcs_username']").on('blur', APP_CREATE.check_vcs_username);
          $dlg.find("input[name='vcs_password']").on('blur', APP_CREATE.check_vcs_password);
          $dlg.find("input[name='vcs_type']").on('click', APP_CREATE._change_vcs_type);
          $dlg.find("#form_app").on('submit', function(){
            return APP_CREATE.submit_create();
          });
          // 弹窗每次重新注入 DOM，认证方式要按当前地址重新同步一次
          if (typeof opsanySyncVcsAuth === 'function'){ opsanySyncVcsAuth(); }
          $dlg.find("#code").focus();
        },
        // 弹窗内的错误提示
        _show_error:function(message){
          var $box = $("#create_app_error");
          if(!$box.length){
            return;
          }
          if(message){
            $("#create_app_error_text").text(message);
            $box.show();
          }else{
            $("#create_app_error_text").text('');
            $box.hide();
          }
        },
        // 弹窗内提交（AJAX），失败时就地提示，成功后跳转应用详情
        submit_create:function(){
          $(".tips").text('');
          APP_CREATE._show_error('');
          if(!APP_CREATE._validate_all()){
            return false;
          }
          var url = BLUEKING.config.paas_host() + 'app/';
          var $btn = $("#submit_form_create");
          $btn.attr('disabled', 'disabled');
          var loading = art.dialog({
            id: "create_app_loading",
            width: 300,
            lock: true,
            content: APP_CREATE._t("creating_app", '正在创建应用，请稍后...')
          });
          $.ajax({
            type: 'POST',
            url: url,
            data: $("#form_app").serialize(),
            dataType: 'json',
            headers: {'X-Requested-With': 'XMLHttpRequest'},
            success: function(resp){
              loading.remove();
              if(resp && resp.result){
                $('#create_app_dialog').remove();
                window.location.href = (resp.data && resp.data.url) ? resp.data.url : url;
              }else{
                $btn.removeAttr('disabled');
                APP_CREATE._show_error((resp && resp.message) ? resp.message : APP_CREATE._t("create_app_failed", '创建应用失败，请稍后重试'));
              }
            },
            error: function(){
              loading.remove();
              $btn.removeAttr('disabled');
              APP_CREATE._show_error(APP_CREATE._t("create_app_failed", '创建应用失败，请稍后重试'));
            }
          });
          return false;
        }
    }
})(),
// 应用基本信息页面相关函数
APP_INFO = (function(){
    return{
        // 保存基本信息
        save_base_info:function(){
            // 验证前台输入
            var flag = false
            flag = APP_CREATE.check_app_name();
            if(!flag){return false;}
            flag = APP_CREATE.check_developer();
             if(!flag){return false;}
             // 后台保存
             var app_code = $("#app_code_id").val();
             var modify_app_url = BLUEKING.config.paas_host() +'app/' +app_code + '/';

             $.ajax({
                type: 'POST',
                url: modify_app_url,
                data: {
                     'operate': 'base',
                     'name': $.trim($("#name").val()),
                     'developer': $.trim($("#developer").val()),
                     'app_tags': $.trim($("#app_tags").val())
                 },
                success: function(data){
                   flag = data.result;
                   if(!flag){
                       $('#tip_name').html(data.message);
                   }else{
                       $("#app_tags_dis").html($("#app_tags option[value="+ $("#app_tags").val() +"]").text());
                   }
                },
                dataType: 'json',
                async: false,
              });

             return flag;
        },
        // 获取代码仓库的密码
        get_vcs_password:function(){
          var app_code = $("#app_code_id").val();
          var vcs_password = '';
          var url = BLUEKING.config.paas_host() +'app/' +app_code + '/vcs/password/';
          $.ajax({
                type: 'GET',
                url: url,
                data: {},
                success: function(resp){
                   vcs_password = resp.data.password;
                },
                dataType: 'json',
                async: false,
            });
            return vcs_password;
        },
        // 保存应用简介
        save_introduction: function(){
            // 验证前台输入
            var flag = false;
            flag = APP_CREATE.check_introduction();
              if(!flag){return false;}
              // 后台保存
              var app_code = $("#app_code_id").val();
             var modify_app_url = BLUEKING.config.paas_host() +'app/' +app_code + '/';

              $.ajax({
                type: 'POST',
                url: modify_app_url,
                data: {
                     'operate': 'introduction',
                     'introduction': $.trim($("#introduction").val())
                 },
                success: function(data){
                  flag = data.result;
                   if(!flag){
                       $('#tip_introduction').html(data.message);
                   }
                },
                dataType: 'json',
                async: false,
              });

             return flag;
        },
        // 保存源代码信息
        save_vcs:function(){
            // 验证前台输入
            var flag = false;
            flag = APP_CREATE.check_vcs_url();
              if(!flag){return false;}
              flag = APP_CREATE.check_vcs_username();
              if(!flag){return false;}
              flag = APP_CREATE.check_vcs_password();
              if(!flag){return false;}
              // 后台保存
              var app_code = $("#app_code_id").val();
             var modify_app_url = BLUEKING.config.paas_host() +'app/' +app_code + '/';

             $.ajax({
                type: 'POST',
                url: modify_app_url,
                data: {
                     'operate': 'vcs',
                     'vcs_type': $("#vcs_type_id").val(),
                     'vcs_url': $.trim($("#vcs_url").val()),
                     'vcs_username': $.trim($("#vcs_username").val()),
                     'vcs_password': $.trim($("#vcs_password").val()),
                     'vcs_auth_type': ($("#vcs_auth_type").val() || 'password'),
                     'vcs_private_key': $("#vcs_private_key").val() || ''
                 },
                success: function(data){
                   flag = data.result;
                   if(!flag){
                       $('#tip_vcs').html(data.message);
                   }
                },
                dataType: 'json',
                async: false,
              });

             return flag;
        },
        // 保存db信息
        save_db_info: function(){
            // 验证前台输入
            var flag = false;
            flag = APP_CREATE.check_db_host();
            if(!flag){return false;}
            flag = APP_CREATE.check_db_port();
            if(!flag){return false;}
            flag = APP_CREATE.check_db_username();
            if(!flag){return false;}
            // 后台保存
            var app_code = $("#app_code_id").val();
           var modify_app_url = BLUEKING.config.paas_host() +'app/' +app_code + '/';

           $.ajax({
              type: 'POST',
              url: modify_app_url,
              data: {
                   'operate': 'db',
                   'db_type': $("#db_type_id").val(),
                   'db_host': $.trim($("#db_host").val()),
                   'db_port': $.trim($("#db_port").val()),
                   'db_username': $.trim($("#db_username").val()),
                   'db_password': $.trim($("#db_password").val()),
               },
              success: function(data){
                 flag = data.result;
                 if(!flag){
                     $('#tip_db').html(data.message);
                 }
              },
              dataType: 'json',
              async: false,
            });

           return flag;
        },
        // 获取应用访问地址信息
        get_access_info:function(app_code){
            var url = BLUEKING.config.paas_host() + "app/"+app_code+"/status/";
            $.get(url, {}, function(resp){
                data = resp.data;
                app_test_url = data.app_test_url;
                app_prod_url = data.app_prod_url;
                if(data.status == 1 || data.status == 2){
                    $("#test_access_span").html( '<a href="'+app_test_url+'" target="_blank" >'+app_test_url+'</a>');
                }else{
                  $("#test_access_span").html('<span data-toggle="tooltip" data-placement="top" title="应用未提测或已下架">'+app_test_url+'</span>');
                }

                if(data.status == 1 || data.status == 3){
                    $("#prod_access_span").html( '<a href="'+app_prod_url+'" target="_blank" >'+app_prod_url+'</a>');
                }else{
                    $("#prod_access_span").html('<span data-toggle="tooltip" data-placement="top" title="应用未上线或已下架">'+app_prod_url+'</span>');
                }
            }, 'json');
        },
    }
})()
//页面元素绑定事件
// 个人信息页面
$("#show_password_change").on('click', APP_PROFILE.change_password);
$("#show_modify_user").on('click', APP_PROFILE.show_modify_user);
// 我的应用页面
$("#set_hide_offline").on('change', APP_LIST.search_app);
$("#j_display_all_app").on('click', APP_LIST.search_app);
// 创建应用弹窗（右上角按钮、空列表提示里的「立即创建」，列表是 ajax 渲染的，用事件委托）
$(document).on('click', '.j_create_app', APP_CREATE.open_create_dialog);
$("#close_span").on('click', APP_LIST.clear_search_input);
$("#search_app").keyup(function(e){
    var search_val = $.trim($("#search_app").val());
    if(search_val){
          $("#close_span").css('display', '');
        }else{
              $("#close_span").css('display', 'none');
       }
      // 回车事件
      if(e.keyCode=='13'){
        $('#j_display_all_app').click();
      }
});
//  创建应用 & 基本信息 输入元素onblur事件
$("input[name='code']").on('blur', APP_CREATE.check_app_code);
$("input[name='name']").on('blur', APP_CREATE.check_app_name);
$("input[name='introduction']").on('blur', APP_CREATE.check_introduction);
$("input[name='vcs_url']").on('blur', APP_CREATE.check_vcs_url);
$("input[name='vcs_username']").on('blur', APP_CREATE.check_vcs_username);
$("input[name='vcs_password']").on('blur', APP_CREATE.check_vcs_password);
// SaaS应用基本信息页面
$("input[name='db_host']").on('blur', APP_CREATE.check_db_host);
$("input[name='db_port']").on('blur', APP_CREATE.check_db_port);
$("input[name='db_username']").on('blur', APP_CREATE.check_db_username);

// 取消按钮事件
$(".can_a").click(function(){
    $(this).hide();
    $(this).next('.operate').attr({"data": "0"});
    $(this).next('.operate').html("编辑");
    var cur_class = $(this).next('.operate').attr('edit-class');
    if(cur_class=='base'){$("#developer_div").hide();}
    // 更新输入选项
    $(".col_main ."+cur_class).each(function(){
        var cur_value = $(this).text();
        $(this).show();
        $(this).prev('.app-edit').hide();
        $(this).parents('.app-info').find('.app-info-tips').text('');
        // 密码不显示明文
        if($(this).attr('id')=='vcs_password_value'){
          $(".password_show").show();
          $(".password_show").attr('data', '0');
          $(".password_show").attr('title', '显示密码');
          $(".password_show").html('<i class="bk-icon icon-eye t_b t_s12" style="transform: scale(0.8,0.8);"></i>');
          $(this).prev('.app-edit').val('');
        }else{
          $(this).prev('.app-edit').val(cur_value);
        }
    });
})
// // 编辑、保存按钮事件
$(".operate").click(function(){
    // 当前按钮状态
    var stat = $(this).attr("data");
    var cur_class = $(this).attr('edit-class');
    // 编辑状态
    if(stat=='0'){
        // 更改状态
        $(this).attr({"data": "1"});
        $(this).html("保存");
        $(this).prev('.can_a').show();
        // 隐藏text值
        $(".col_main ."+cur_class).hide();
          // 显示input、text等输入选项
        $("."+cur_class).prev('.app-edit').show();
        switch (cur_class){
            case 'base':
                $("#developer_div").show();
                $("#app_tags_div").show();
                break;
            case 'vcs':
                $("."+cur_class).prev('.app-edit').css('display', 'inline-block');
                $(".password_show").hide();
                break;
            case 'db':
                $("."+cur_class).prev('.app-edit').css('display', 'inline-block');
                $(".password_show").hide();
                break;
        }
    }else{
        var op_flag = false;
        switch (cur_class){
            case 'base':
                op_flag = APP_INFO.save_base_info();
                break;
            case 'introduction':
                op_flag = APP_INFO.save_introduction();
                break;
            case 'vcs':
                op_flag = APP_INFO.save_vcs();
                break;
            case 'db':
                op_flag = APP_INFO.save_db_info();
        }
        // 保存成功操作
        if(op_flag){
            $(this).attr({"data": "0"});
            $(this).html("编辑");
            $(this).prev('.can_a').hide();
            // 隐藏input、text等输入选项
            $("."+cur_class).prev('.app-edit').hide();
            if(cur_class=='base'){$("#developer_div").hide();$("#app_tags_div").hide();}
            // 更新输入选项
            $(".col_main ."+cur_class).each(function(){
                var cur_value = $.trim($(this).prev('.app-value').val());
                $(this).show();
                // 密码不显示明文
                if($(this).attr('id')=='vcs_password_value'){
                  $(this).html('******');
                  $(this).prev('.app-value').val('')
                  $(".password_show").show();
                  $(".password_show").attr('data', '0');
                  $(".password_show").attr('title', '显示密码');
                  $(".password_show").html('<i class="bk-icon icon-eye t_b t_s12" style="transform: scale(0.8,0.8);"></i>');
                }else{
                  $(this).text(cur_value);
                }
            });
        }
    }
})
// 渲染多选择框
$("#developer_select").select2( {placeholder:"负责人，可选多个"}).on("change", function(e) {
    var vals = e.val || $(this).val() || [];
    $("#developer").val([].concat(vals).join(';'));
});
// 用户列表异步补（页面渲染时只预置了当前用户）
APP_CREATE._fill_developers($("#developer_select"));
// 代码仓库提示
$("input[name='vcs_type']").click(APP_CREATE._change_vcs_type);
// 显示/ 隐藏 代码仓库密码
$(".password_show").click(function(){
  var data = $(this).attr('data');
  if(data=='0'){
    $(this).attr('data', '1');
    // 获取用户密码
    var vcs_password = APP_INFO.get_vcs_password();
    $("#vcs_password_value").html(vcs_password);
    $(this).attr('title', '隐藏密码');
    $(this).html('<i class="bk-icon icon-eye-slash t_b t_s12" style="transform: scale(0.8,0.8);"></i>');
  }else{
    $("#vcs_password_value").html('******');
    $(this).attr('data', '0');
    $(this).attr('title', '显示密码');
    $(this).html('<i class="bk-icon icon-eye t_b t_s12" style="transform: scale(0.8,0.8);"></i>');
  }
})

// 创建应用弹窗里的 Git 密码：默认掩码，点小眼睛看明文。
// 用原生 element.type 赋值 —— paas 页面加载的是 jQuery 1.8.2，
// 对 input 执行 attr('type', ...) 会直接抛 "type property can't be changed"。
$(document).on('click', '.vcs_pwd_eye', function () {
  var input = $(this).closest('.input-group').find('input[name="vcs_password"]')[0];
  if (!input) {
    return;
  }
  var hidden = input.type === 'password';
  input.type = hidden ? 'text' : 'password';
  $(this).find('.glyphicon')
    .toggleClass('glyphicon-eye-close', !hidden)
    .toggleClass('glyphicon-eye-open', hidden);
});
