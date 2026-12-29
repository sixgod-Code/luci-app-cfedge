'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('cfedge', '模块 2：CF Workers 零 VPS 多国兜底',
			'完全独立于 VPS 的 0 元防失联通道：自动将本机实测 Top 优选 IP 与多个 ProxyIP 国家（如 JP / KR / SG）组合生成 OpenClash 节点集，并可选回写 Worker KV 同步给手机小飞机。');

		s = m.section(form.NamedSection, 'worker', 'worker', 'Worker 与多国节点生成设置');
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', '启用模块 2（CF Workers 多国兜底）');
		o.rmempty = false;

		o = s.option(form.Value, 'host', 'Worker 自定义域名 (SNI / Host)',
			'例如 <code>edge.your-domain.example.com</code>（不带 https://）。');
		o.depends('enabled', '1');

		o = s.option(form.Value, 'port', '端口');
		o.datatype = 'port';
		o.default = '443';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'uuid', 'Worker VLESS UUID');
		o.password = true;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'regions', '出口中转国家列表 (wk 参数)',
			'空格或逗号分隔，推荐 <code>JP KR SG</code>（日本/韩国/新加坡）。非 CF 站直出香港 CF，套 CF 站自动拐弯走所选国家。');
		o.default = 'JP KR SG';
		o.depends('enabled', '1');

		o = s.option(form.ListValue, 'per_region', '每个国家生成节点条数',
			'3 个国家 × 每国 3 条 = 共 9 条双冗余节点；追求极简面板可随时改为 1 或 2 条。');
		o.value('1', '每国 1 条（极简）');
		o.value('2', '每国 2 条（均衡）');
		o.value('3', '每国 3 条（双冗余推荐）');
		o.value('4', '每国 4 条');
		o.value('5', '每国 5 条');
		o.default = '3';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'name_prefix', '节点中缀标识',
			'配合下方入口标识最终生成如 <code>🇯🇵 日本-CF(港入优选1)</code>、<code>🇰🇷 韩国-CF(港入优选1)</code>、<code>🇸🇬 新加坡-CF(港入优选1)</code>，与 VPS 括号命名完全统一。');
		o.default = 'CF';
		o.depends('enabled', '1');

		o = s.option(form.ListValue, 'colo_tag_mode', '实测入口机房标识（防正则串组）',
			'把本机测出的 CF 入口机房动态写入节点名，一眼看清「入口机房 + CF 站出口国家」，且默认中文单字标识 100% 避开 OpenClash 地区正则。');
		o.value('cn', '中文入口标签（推荐：港入 / 东入 / 新入，零正则冲突）');
		o.value('code', '字母安全简写（HG / NRT / SIN，零正则冲突）');
		o.value('none', '不显示入口机房（仅显示出口国家）');
		o.default = 'cn';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'early_data', 'WebSocket 0-RTT Early Data (字节)',
			'Mihomo / sing-box 推荐 <code>2560</code>；填 <code>0</code> 关闭。');
		o.datatype = 'uinteger';
		o.default = '2560';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'fingerprint', 'TLS 指纹');
		o.default = 'chrome';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'output_file', 'OpenClash 本地节点集路径');
		o.default = '/etc/openclash/proxy_provider/cfedge_worker.yaml';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'provider_name', 'OpenClash Provider 名称');
		o.default = 'CF-Workers';
		o.depends('enabled', '1');

		o = s.option(form.Flag, 'kv_sync_enabled', '同步 Top N 优选 IP 回写 Worker KV（供手机小飞机订阅）',
			'开启后，每次测速达标将自动通过优选 IP 向 Worker 的 <code>/api/config</code> 写入最新 <code>yx</code> 列表。');
		o.default = '0';
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'kv_admin_path', 'Worker 自定义管理路径 (d 参数)',
			'例如 <code>/my-admin-path</code>（留空不执行 KV 同步）。');
		o.password = true;
		o.depends('kv_sync_enabled', '1');

		o = s.option(form.Value, 'kv_tag_prefix', '手机订阅节点名前缀',
			'同步到 Worker KV <code>yx</code> 中的节点标签前缀，例如 <code>🇯🇵 日本-CF</code>（自动生成 <code>🇯🇵 日本-CF(港入优选1)</code>）。');
		o.default = '🇯🇵 日本-CF';
		o.depends('kv_sync_enabled', '1');

		return m.render();
	}
});
