'use strict';
'require view';
'require rpc';
'require ui';
'require poll';

var callStatus = rpc.declare({
	object: 'luci.cfedge',
	method: 'status',
	expect: {}
});

var callResults = rpc.declare({
	object: 'luci.cfedge',
	method: 'results',
	expect: {}
});

var callLog = rpc.declare({
	object: 'luci.cfedge',
	method: 'log',
	expect: {}
});

var callRun = rpc.declare({
	object: 'luci.cfedge',
	method: 'run',
	expect: {}
});

var callApply = rpc.declare({
	object: 'luci.cfedge',
	method: 'apply',
	expect: {}
});

var callClearLog = rpc.declare({
	object: 'luci.cfedge',
	method: 'clear_log',
	expect: {}
});

function badge(text, bg, fg) {
	return E('span', {
		style: 'display:inline-block;padding:2px 8px;border-radius:10px;font-size:12px;font-weight:600;background:' + bg + ';color:' + (fg || '#fff') + ';'
	}, text);
}

function renderStatusGrid(st, res) {
	var runBadge = st.running
		? badge('测速运行中...', '#d97706')
		: (st.enabled ? badge('已启用 (待命)', '#16a34a') : badge('未启用', '#64748b'));

	var vpsBadge = st.vps_enabled
		? badge('已开启 · ' + (st.vps_nodes || 0) + ' 条节点', '#2563eb')
		: badge('未开启', '#64748b');

	var workerBadge = st.worker_enabled
		? badge('已开启 · ' + (st.worker_nodes || 0) + ' 条节点' + (st.kv_sync_enabled ? ' + KV同步' : ''), '#7c3aed')
		: badge('未开启', '#64748b');

	var lastStatus = res.status === 'ok'
		? badge('正常 (' + (res.total_valid || 0) + '/' + (res.total_probed || 0) + ' 达标)', '#16a34a')
		: (res.status === 'guard_triggered'
			? badge('熔断保护 (保留旧配置)', '#dc2626')
			: badge('尚未运行', '#64748b'));

	return E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', style: 'width:22%;font-weight:600' }, '服务与定时状态'),
			E('td', { 'class': 'td left' }, [
				runBadge,
				' ',
				E('span', { style: 'margin-left:8px;opacity:0.85' },
					st.cron_enabled ? ('定时规则: ' + (st.cron_schedule || '-')) : '定时任务已关闭')
			])
		]),
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', style: 'font-weight:600' }, '模块 1：VPS 套盾优选'),
			E('td', { 'class': 'td left' }, [ vpsBadge ])
		]),
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', style: 'font-weight:600' }, '模块 2：CF Workers 兜底'),
			E('td', { 'class': 'td left' }, [ workerBadge ])
		]),
		E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', style: 'font-weight:600' }, '最近一次优选结果'),
			E('td', { 'class': 'td left' }, [
				lastStatus,
				' ',
				E('span', { style: 'margin-left:8px;opacity:0.85' },
					(res.updated_at ? ('时间: ' + res.updated_at) : '') +
					(res.client_ip ? (' · 物理出口 IP: ' + res.client_ip) : '') +
					(res.probe_host ? (' · 探测域: ' + res.probe_host) : ''))
			])
		])
	]);
}

function renderTopTable(res) {
	var top = Array.isArray(res.top) ? res.top : [];
	var rows = [
		E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th', style: 'width:8%' }, '排名'),
			E('th', { 'class': 'th', style: 'width:26%' }, '优选边缘 IP'),
			E('th', { 'class': 'th', style: 'width:16%' }, '落地机房 (PoP)'),
			E('th', { 'class': 'th', style: 'width:16%' }, 'TCP 握手'),
			E('th', { 'class': 'th', style: 'width:18%' }, 'TTFB 首字节'),
			E('th', { 'class': 'th', style: 'width:16%' }, '校验状态')
		])
	];

	if (top.length === 0) {
		rows.push(E('tr', { 'class': 'tr placeholder' }, [
			E('td', { 'class': 'td', colspan: '6', style: 'text-align:center;opacity:0.7;padding:16px' },
				'暂无优选排行数据，请点击上方「立即测速并更新」。')
		]));
	} else {
		top.forEach(function(item) {
			var coloBg = item.colo === 'HKG' ? '#16a34a' : '#2563eb';
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, '#' + item.rank),
				E('td', { 'class': 'td', style: 'font-family:monospace;font-weight:600' }, item.ip),
				E('td', { 'class': 'td' }, [ badge(item.colo || '-', coloBg) ]),
				E('td', { 'class': 'td' }, (item.tcp_ms || 0) + ' ms'),
				E('td', { 'class': 'td', style: 'font-weight:600' }, (item.ttfb_ms || 0) + ' ms'),
				E('td', { 'class': 'td' }, [ badge('通过', '#16a34a') ])
			]));
		});
	}

	return E('table', { 'class': 'table' }, rows);
}

return view.extend({
	load: function() {
		return Promise.all([ callStatus(), callResults(), callLog() ]);
	},

	render: function(data) {
		var statusBox = E('div', { id: 'cfedge-status-box' }, [ renderStatusGrid(data[0], data[1]) ]);
		var topBox = E('div', { id: 'cfedge-top-box' }, [ renderTopTable(data[1]) ]);
		var logPre = E('pre', {
			id: 'cfedge-log-box',
			style: 'max-height:300px;overflow:auto;padding:12px;border-radius:6px;background:#0f172a;color:#e2e8f0;font-size:12px;line-height:1.5;white-space:pre-wrap;word-break:break-all;'
		}, (data[2] && data[2].log) ? data[2].log : '暂无运行日志。');

		var btnRun = E('button', {
			'class': 'btn cbi-button cbi-button-apply',
			click: ui.createHandlerFn(this, function() {
				return callRun().then(function(r) {
					if (r && r.started) {
						ui.addNotification(null, E('p', '已启动后台实测任务，下方排行与日志将自动刷新。'), 'info');
					} else {
						ui.addNotification(null, E('p', '已有测速任务正在运行中，请稍候。'), 'warning');
					}
				});
			})
		}, '🚀 立即测速并更新');

		var btnApply = E('button', {
			'class': 'btn cbi-button cbi-button-action',
			style: 'margin-left:8px',
			click: ui.createHandlerFn(this, function() {
				return callApply().then(function(r) {
					if (r && r.started === false) {
						ui.addNotification(null, E('p', '已有测速或同步任务正在运行中，请稍候。'), 'warning');
					} else {
						ui.addNotification(null, E('p', '已触发重生成节点文件并热重载 OpenClash。'), 'info');
					}
				});
			})
		}, '♻️ 仅重生成节点并热重载');

		var btnClear = E('button', {
			'class': 'btn cbi-button cbi-button-reset',
			style: 'margin-left:8px',
			click: ui.createHandlerFn(this, function() {
				return callClearLog().then(function() {
					logPre.textContent = '日志已清空。';
				});
			})
		}, '🧹 清空日志');

		poll.add(function() {
			return Promise.all([ callStatus(), callResults(), callLog() ]).then(function(d) {
				var sb = document.getElementById('cfedge-status-box');
				var tb = document.getElementById('cfedge-top-box');
				var lb = document.getElementById('cfedge-log-box');
				if (sb) {
					sb.innerHTML = '';
					sb.appendChild(renderStatusGrid(d[0], d[1]));
				}
				if (tb) {
					tb.innerHTML = '';
					tb.appendChild(renderTopTable(d[1]));
				}
				if (lb) {
					lb.textContent = (d[2] && d[2].log) ? d[2].log : '暂无运行日志。';
					lb.scrollTop = lb.scrollHeight;
				}
			});
		}, 3);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, 'CF 边缘优选 — 状态与排行'),
			E('div', { 'class': 'cbi-map-descr' },
				'基于本机宽带物理直连探测 Cloudflare 最优边缘 IP，1 次测速同时驱动「模块 1：VPS 套盾优选」与「模块 2：CF Workers 多国兜底」，零常驻进程，带熔断保护。'),
			E('div', { 'class': 'cbi-section' }, [
				E('div', { style: 'margin-bottom:12px' }, [ btnRun, btnApply, btnClear ]),
				statusBox
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '当前生效的 Top 优选边缘 IP 排行榜'),
				topBox
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, '运行日志 (实时刷新)'),
				logPre
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
