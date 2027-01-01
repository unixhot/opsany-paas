/**
* Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
* Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
* Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
* http://opensource.org/licenses/MIT
* Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
*/
  // base_app页面内容
  BASE_APP = (function(){
    return{
      // 文案统一从 window.I18N 取（base.html 注入），取不到时回落中文
      _t:function(key){
        return (window.I18N && window.I18N[key]) || '';
      },
      // 快捷入口：测试/正式环境的四种组合
      // 结构与 base_app.html 里的 #pro-test 保持一致（标签一行、入口一行），
      // 一行放不下四个字会被侧栏裁掉，所以不要改回 inline + margin-left
      _render_pro_test:function(opt){
        var t = BASE_APP._t;
        var test_part = opt.test_on
            ? '<a href="'+opt.test_url+'" target="_blank" class="pro_test_item">'+t('test_env')+'</a>'
            : '<span class="pro_test_item is-off" data-toggle="tooltip" data-placement="top" title="'+t('test_offline_tip')+'">'+t('test_env')+'</span>';
        var prod_part = opt.prod_on
            ? '<a href="'+opt.prod_url+'" target="_blank" class="pro_test_item">'+t('prod_env')+'</a>'
            : '<span class="pro_test_item is-off" data-toggle="tooltip" data-placement="left" title="'+t('prod_offline_tip')+'">'+t('prod_env')+'</span>';
        $("#pro-test").html(
            '<span class="pro_test_label">'+t('quick_entry')+'</span>' +
            '<span class="pro_test_items">' + test_part + prod_part + '</span>'
        );
      },
      pro_test_on:function(app_test_url, app_prod_url){
        BASE_APP._render_pro_test({test_on: true, prod_on: true, test_url: app_test_url, prod_url: app_prod_url});
      },
      pro_test_off:function(app_test_url, app_prod_url){
        BASE_APP._render_pro_test({test_on: false, prod_on: false, test_url: app_test_url, prod_url: app_prod_url});
      },
      pro_on_test_off:function(app_test_url, app_prod_url){
        BASE_APP._render_pro_test({test_on: false, prod_on: true, test_url: app_test_url, prod_url: app_prod_url});
      },
      pro_off_test_on:function(app_test_url, app_prod_url){
        BASE_APP._render_pro_test({test_on: true, prod_on: false, test_url: app_test_url, prod_url: app_prod_url});
      },
      refresh_app_status:function(app_code){
          var url = BLUEKING.config.paas_host() + "app/"+app_code+"/status/";
          $.get(url, {}, function(resp){
              data = resp.data;
              app_test_url = data.app_test_url;
              app_prod_url = data.app_prod_url;
              if(data.status == 1){
                  BASE_APP.pro_test_on(app_test_url, app_prod_url);
              }
              else if(data.status == 2){
                  BASE_APP.pro_off_test_on(app_test_url, app_prod_url);
              }else if(data.status == 3){
                  BASE_APP.pro_on_test_off(app_test_url, app_prod_url);
              }else{
                  BASE_APP.pro_test_off(app_test_url, app_prod_url);
              }
              // 渲染应用名称
              $("#app_info_name_id").text(data.app_name);
              $("#app_info_name_id").attr('title', data.app_name);
              // logo
              $("#app_logo_now").attr('src', data.app_log_url);
          }, 'json');
      },
      modify_app_logo: function(app_code, is_saas){
        var logo_test = $("#logo_m");
        if(is_saas){
          var url_prefix = 'saas';
        }else{
          var url_prefix = 'app'
        }
        var url = BLUEKING.config.paas_host() + url_prefix +"/"+app_code+"/logo/";
        $("#form_logo").attr('action', url)
        art.dialog({
              title: "温馨提示",
              width: 340,
              icon: 'warning',
              lock: true,
              content: $("#div_m_logo").get(0),
              ok: function(){
                var value =document.getElementById("logo_m").value;
              if(value == '' || value==null){
                $("#logo_error_tips").html('请选择要上传的图片');
                return false;
              }
              else if(value.substring(value.lastIndexOf(".")+1)!="png"){
                $("#logo_error_tips").html('上传图片必须为png格式');
                return false;
              }
              else if(logo_test.get(0).files[0].size > 6*1024*1024){
                $("#logo_error_tips").html('图片大小限制为6M');
                return false;
              }
              else{
                $('#form_logo').target="logo_target_frame";
                $('#form_logo').submit();
              }
              },
              okVal: "确定",
              cancel: function(){},
            cancelVal: "取消"
        });
      }
    }
  })()

