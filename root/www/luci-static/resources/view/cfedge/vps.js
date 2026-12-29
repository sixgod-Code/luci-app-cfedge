'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('cfedge', '模块 1：VPS 前置 CF 优选（套盾回源）',
			'将测出的最优 CF 边缘 IP 套在你自己的 VPS（如 GCP 俄勒冈 / Vultr）CF-WS 节点前面：入口走香港高优直连，最终出口仍是你的纯净 VPS IP。');

		s = m.section(form.NamedSection, 'vps_output', 'vps_output', '输出文件与热重载设置');
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', '启用模块 1（VPS 套盾优选）');
		o.rmempty = false;

		o = s.option(form.Value, 'output_file', 'OpenClash 本地节点集路径',
			'在 OpenClash 主配置的 <code>proxy-providers</code> 中以 <code>type: file</code> 引用此路径即可。');
		o.default = '/etc/openclash/proxy_provider/cfedge_vps.yaml';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'provider_name', 'OpenClash Provider 名称',
			'需与主配置 <code>proxy-providers</code> 下的名称一致，用于 0 秒热重载。');
		o.default = 'VPS-CF加速';
		o.depends('enabled', '1');

		o = s.option(form.ListValue, 'colo_tag_mode', '实测入口机房标识（防正则串组）',
			'自动把本机测出的入口机房写入节点名，例如 <code>🇺🇸 GCP俄勒冈-CF(港入优选1)</code>，100% 避开 OpenClash 地区正则。');
		o.value('cn', '中文入口标签（推荐：港入 / 东入 / 新入，零正则冲突）');
		o.value('code', '字母安全简写（HG / NRT / SIN，零正则冲突）');
		o.value('none', '不显示入口机房');
		o.default = 'cn';
		o.depends('enabled', '1');

		o = s.option(form.Flag, 'verify_vps_host', '对 VPS 回源域名二次防 403 校验',
			'写入前逐一确认所选 IP 访问你的 VPS 回源域名不返回 403，失败则自动顺延下一个优选 IP。');
		o.default = '1';
		o.rmempty = false;
		o.depends('enabled', '1');

		s = m.section(form.GridSection, 'vps', 'VPS 回源目标列表（支持配置多台 VPS）');
		s.addremove = true;
		s.anonymous = false;
		s.nodescriptions = true;

		o = s.option(form.Flag, 'enabled', '启用');
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'name_prefix', '节点名前缀',
			'填写地区与名称（如 <code>🇺🇸 GCP俄勒冈</code>），最终自动生成 <code>🇺🇸 GCP俄勒冈-CF(港入优选1)</code>，避开“直连/拒绝/备用”等过滤词。');
		o.rmempty = false;

		o = s.option(form.Value, 'host', 'CF 回源域名 (SNI / Host)');
		o.rmempty = false;

		o = s.option(form.Value, 'port', '端口');
		o.datatype = 'port';
		o.default = '443';
		o.modalonly = true;

		o = s.option(form.Value, 'uuid', 'VLESS UUID');
		o.password = true;
		o.rmempty = false;
		o.modalonly = true;

		o = s.option(form.Value, 'ws_path', 'WebSocket 路径 (Path)');
		o.default = '/';
		o.modalonly = true;

		o = s.option(form.ListValue, 'count', '前置优选条数');
		o.value('1', '1 条');
		o.value('2', '2 条');
		o.value('3', '3 条（推荐）');
		o.value('4', '4 条');
		o.value('5', '5 条');
		o.default = '3';

		o = s.option(form.Value, 'fingerprint', 'TLS 指纹');
		o.default = 'chrome';
		o.modalonly = true;

		o = s.option(form.Flag, 'udp', '开启 UDP');
		o.default = '1';
		o.modalonly = true;

		return m.render();
	}
});
