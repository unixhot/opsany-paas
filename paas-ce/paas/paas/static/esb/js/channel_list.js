/**
* Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
* Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
* Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
* http://opensource.org/licenses/MIT
* Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
*/
$(function() {
    $('.mymodal-backdrop').bind('click', function () {
        $('body').removeClass('menu-active');
        $('.dropdown .dropdown-content').hide();
    });
    $('#search_channel_system').select2();

    function clearSelection() {
        var sel;
        if ( (sel = document.selection) && sel.empty ) {
            sel.empty();
        } else {
            if (window.getSelection) {
                window.getSelection().removeAllRanges();
            }
            var activeEl = document.activeElement;
            if (activeEl) {
                var tagName = activeEl.nodeName.toLowerCase();
                if ( tagName == "textarea" ||
                    (tagName == "input" && activeEl.type == "text") ) {
                    // Collapse the selection to the end
                    activeEl.selectionStart = activeEl.selectionEnd;
                }
            }
        }
    }
    var channels_manager = {
        get_selected_channel_ids: function() {
            var result = []
            $('input[name="channel_id"]:checked').each(function(i, j){
                result.push($(j).val());
            });
            return result;
        }
    };

    // 为删除按钮绑定事件
    $('#channels_delete').bind('click', function(){
        channel_ids = channels_manager.get_selected_channel_ids();
        if (channel_ids.length === 0) {
            dialog({id: 'bktips', lock: true, title: '<span style="font-size: 15px;">'+gettext('消息')+'</span>', content: '<i class="bk-icon icon-close2" style="color: red"></i> ' + gettext('请先选择待删除的通道！')}).showModal();
            return
        }

        dialog({
          title: "<span style='font-size:15px;'>"+gettext("删除确认")+"</span>",
            width: 300,
            fixed: true,
            content: gettext("该操作不可恢复，是否继续？"),
            ok: function () {
                $.post(
                    UrlMaker.make('channel_deleted'),
                    {
                        channel_ids: channel_ids.join(','),
                    },
                    function(data) {
                        if (!data.error_message) {
                            tmp_msg = ngettext('成功删除 %s 个通道！', '成功删除 %s 个通道！', data.affected_rows);
                            tmp_msg = interpolate(tmp_msg, [data.affected_rows]);
                            dialog({id: 'bktips', fixed: true, content: '<i class="bk-icon icon-check2" style="color: green"></i>  ' + tmp_msg}).show();
                            setTimeout(function(){
                              window.location.reload();
                            }, 2000)
                        } else {
                            dialog({id: 'bktips', fixed: true, title: "<span style='font-size:15px;'>"+gettext("消息")+"</span>", content: '<i class="bk-icon icon-close2" style="color: red"></i> ' + data.error_message}).showModal();
                        }
                    }
                );
            },
            cancel: function () {},
            okValue: gettext("确认删除"),
            cancelValue: gettext("取消")
        }).showModal();
    });

    // 为查询按钮绑定事件
    Handlebars.registerHelper("channel_edit_url", function(value) {
        return UrlMaker.make('channel_edit', {'channel_id': value});
    });

    var PageConf = Backbone.Model.extend();
    var SearchConf = new PageConf();
    var SortConf = new PageConf();
    // 分页状态：page_size 为 0 表示「按可视高度自适应」
    var PagerConf = new PageConf();
    PagerConf.set({page: 1, page_size: 0});

    // 自适应每页条数：把表格高度撑到「视口底部 - 分页条」，再按行高算出能放几行。
    // 固定 20 条时，高分辨率下下面空一大片、小屏又要滚动，怎么算都不合适。
    var AUTO_ROW_HEIGHT = 40;    // 单行高度（浏览器实测）
    var AUTO_HEAD_HEIGHT = 56;   // 表头高度（含表头下边框 / sticky 阴影占位，实测）
    var PAGER_RESERVED = 56;     // 分页条 + 底部留白

    // 可用高度：嵌入开发中心时 iframe 的高度是「跟着内容走的」，
    // 用 window.innerHeight 会形成反馈（表格变矮 → iframe 变矮 → 行数再变少 → 塌成几行）。
    // 所以嵌入态改用父窗口的可视高度减掉 iframe 在父页里的位置。
    function visible_viewport_height() {
        try {
            if (window.self !== window.top && window.frameElement && window.parent) {
                var rect = window.frameElement.getBoundingClientRect();
                return Math.max(240, window.parent.innerHeight - Math.round(rect.top));
            }
        } catch (e) {
            // 跨域读不到就用自身视口
        }
        return window.innerHeight;
    }

    function compute_auto_page_size() {
        var $box = $('#table_channels');
        if (!$box.length) {
            return 20;
        }
        var avail = visible_viewport_height() - $box.offset().top - PAGER_RESERVED;
        avail = Math.max(200, Math.floor(avail));
        var rows = Math.floor((avail - AUTO_HEAD_HEIGHT) / AUTO_ROW_HEIGHT);
        rows = Math.max(5, Math.min(200, rows || 20));
        // 高度按「表头 + 整行」给，不要直接给 avail —— 否则最后一行会被切掉半截
        $box.css('max-height', (AUTO_HEAD_HEIGHT + rows * AUTO_ROW_HEIGHT + 2) + 'px');
        return rows;
    }

    // 支持排序的字段，与后端 ORDERING_FIELDS 白名单保持一致
    var SORT_FIELDS = ['name', 'path', 'last_modified_time', 'is_active'];

    function get_search_conf() {
        return {
            'system_name': $('#search_channel_system').val(),
            'channel_path': $('#search_channel_path').val(),
            'channel_name': $('#search_channel_name').val(),
        }
    }

    // 生成后端排序参数，如 "path" / "-last_modified_time"；未指定时由后端使用默认排序
    function get_ordering() {
        var field = SortConf.get('sort_field');
        var order = SortConf.get('sort_order');
        if ($.inArray(field, SORT_FIELDS) === -1) {
            return '';
        }
        return (order === 'desc' ? '-' : '') + field;
    }

    var MainView = Backbone.View.extend({
        el: 'body',
        template: Handlebars.compile($('#tmpl_channel_list').html()),
        events: {
            'click #search_channel_btn': function(ev) {
                PagerConf.set({page: 1});
                SearchConf.set(get_search_conf());
            },
            'click th.sortable': function(ev) {
                var field = $(ev.currentTarget).attr('data-sort-field');
                if (!field) {
                    return;
                }
                // 同一字段在升序/降序间切换，切换字段时默认升序
                var order = 'asc';
                if (SortConf.get('sort_field') === field && SortConf.get('sort_order') === 'asc') {
                    order = 'desc';
                }
                PagerConf.set({page: 1});
                SortConf.set({'sort_field': field, 'sort_order': order});
            },
            'click #channel_pager .pager-prev': function() {
                var p = PagerConf.get('page');
                if (p > 1) { PagerConf.set({page: p - 1}); }
            },
            'click #channel_pager .pager-next': function() {
                var p = PagerConf.get('page');
                var c = PagerConf.get('page_count') || 1;
                if (p < c) { PagerConf.set({page: p + 1}); }
            },
            'change #channel_pager .pager-size': function(ev) {
                // value 为 0 表示「自适应」，这时 page_size 存 0，由 compute_auto_page_size 算
                var size = parseInt($(ev.currentTarget).val(), 10) || 0;
                PagerConf.set({page: 1, page_size: size});
            },
            'click .show_esb_url': function(ev) {
                $('body').addClass('menu-active');
                $(ev.currentTarget).find('.dropdown-content').show();
            },
            'click .copy-to-clipboard': function(ev) {
                var btn = ev.currentTarget;
                var input = $(btn).parent().prev();
                var el_tooltip = $(btn).parent().find('.tooltip-inner');

                input[0].select();
                try {
                    document.execCommand("copy");
                    el_tooltip.text(gettext('已复制'));
                } catch(err) {
                    el_tooltip.text(gettext('复制失败，请手动复制'));
                }
                clearSelection();
            },
            'change input[name="channel_id"]': function(ev) {
                // 绑定checkbox修改事件
                target = $(ev.target);
                if (target.is(':checked')) {
                    target.parents('tr').addClass('row-selected');
                } else {
                    target.parents('tr').removeClass('row-selected');
                }
            }
        },
        initialize: function() {
            this.listenTo(SearchConf, 'change', this.render);
            this.listenTo(SortConf, 'change', this.render);
            this.listenTo(PagerConf, 'change', this.render);
        },
        // 分页条：总数 + 每页条数 + 上一页/下一页
        render_pager: function(data) {
            var page = data.page || 1;
            var pageCount = data.page_count || 0;
            var total = data.total || 0;
            var pageSize = data.page_size || 20;
            var manualSize = PagerConf.get('page_size') || 0;
            var autoSize = compute_auto_page_size();
            lastAutoSize = autoSize;
            // 文案从模板的 data-label-* 取，走 Django 的 trans，别在 JS 里写死中文
            var $box = $('#channel_pager');
            var label = {
                total: $box.attr('data-label-total'),
                perPage: $box.attr('data-label-per-page'),
                auto: $box.attr('data-label-per-page-auto'),
                prev: $box.attr('data-label-prev'),
                next: $box.attr('data-label-next')
            };
            var sizes = [20, 50, 100];
            if (sizes.indexOf(autoSize) < 0) {
                sizes.push(autoSize);
            }
            sizes.sort(function(a, b) { return a - b; });
            var options = '<option value="0"' + (manualSize ? '' : ' selected') + '>' +
                          interpolate(label.auto, [autoSize]) + '</option>';
            options += sizes.map(function(n) {
                return '<option value="' + n + '"' + (n === manualSize ? ' selected' : '') + '>' +
                       interpolate(label.perPage, [n]) + '</option>';
            }).join('');
            var html =
                '<span>' + interpolate(label.total, [total]) + '</span>' +
                '<select class="pager-size">' + options + '</select>' +
                '<button type="button" class="pager-btn pager-prev"' + (page <= 1 ? ' disabled' : '') + '>' +
                    label.prev + '</button>' +
                '<span class="pager-info">' + page + ' / ' + (pageCount || 1) + '</span>' +
                '<button type="button" class="pager-btn pager-next"' + (page >= pageCount ? ' disabled' : '') + '>' +
                    label.next + '</button>';
            $box.html(html);
        },
        // 同步表头排序箭头状态
        update_sort_caret: function() {
            var field = SortConf.get('sort_field');
            var order = SortConf.get('sort_order') || 'asc';
            $('#table_channels th.sortable').removeClass('asc desc').each(function() {
                if ($(this).attr('data-sort-field') === field) {
                    $(this).addClass(order);
                }
            });
        },
        render: function() {
            var tmpl = this.template;
            var self = this;
            $.getJSON(
                UrlMaker.make('channel_list'),
                {
                    system_name: SearchConf.get('system_name'),
                    channel_path: SearchConf.get('channel_path'),
                    channel_name: SearchConf.get('channel_name'),
                    ordering: get_ordering(),
                    page: PagerConf.get('page') || 1,
                    page_size: PagerConf.get('page_size') || compute_auto_page_size(),
                },
                function(data) {
                    $('#table_channels').html(tmpl(data));

                    // 后端返回的分页信息同步回状态，翻页按钮才知道边界
                    PagerConf.set({
                        page: data.page || 1,
                        page_count: data.page_count || 0
                    }, {silent: true});
                    self.render_pager(data);

                    $('[data-toggle="tooltip"]').tooltip();
                    self.update_sort_caret();
                }
            )
        }
    });

    var EMainView = new MainView();
    // 视口大小变了就重算一次：自适应模式下每页条数跟着变，表格高度也跟着变
    var autoSizeTimer = null;
    var lastAutoSize = 0;
    $(window).on('resize', function() {
        clearTimeout(autoSizeTimer);
        autoSizeTimer = setTimeout(function() {
            // 手工选过固定条数的，只更新表格高度，不重查数据
            if (PagerConf.get('page_size')) {
                compute_auto_page_size();
                return;
            }
            var size = compute_auto_page_size();
            if (size !== lastAutoSize) {
                lastAutoSize = size;
                PagerConf.set({page: 1}, {silent: true});
                EMainView.render();
            }
        }, 200);
    });
    SearchConf.set(get_search_conf());
    SearchConf.trigger('change');
});
