'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('cfedge', 'CF 边缘优选 — 测速引擎与定时设置',
			'配置本机直连探测规则、定时自动更新周期、Fail-Safe 熔断门槛、OpenClash 热重载接口与候选 IP 池。保存并应用后定时任务自动生效。');

		s = m.section(form.NamedSection, 'global', 'global', '基础与定时任务');
		s.anonymous = true;

		o = s.option(form.Flag, 'enabled', '启用服务');
		o.rmempty = false;

		o = s.option(form.Flag, 'cron_enabled', '启用定时自动优选');
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.option(form.Value, 'cron_schedule', 'Cron 定时表达式',
			'默认 <code>30 5 * * 1</code>（每周一 05:30 自动测速并热重载，避开 OpenClash 凌晨更新窗口）。');
		o.default = '30 5 * * 1';
		o.depends('cron_enabled', '1');

		o = s.option(form.Flag, 'bypass_proxy', '物理直连绕过 OpenClash (GID 65534)',
			'强烈建议开启：以 <code>nobody:nogroup</code> 身份发起探测，避免被旁路由透明代理劫持测出假延迟。');
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'probe_host', '防 403 校验目标域名',
			'留空则自动使用模块 2 的 Worker 域名（或模块 1 首个 VPS 域名），用于验证 IP 未被 Cloudflare SaaS 段封禁。');
		o.placeholder = '留空自动检测';

		o = s.option(form.Value, 'expect_body', '首页预期特征字符串',
			'CFnew Worker 首页默认返回 <code>hello</code>，填此项可 100% 剔除 403/异常边缘 IP；如仅测 VPS 可留空。');
		o.default = 'hello';

		o = s.option(form.Value, 'allowed_colos', '优先落地机房 (PoP 代码)',
			'按优先级从高到低排列，空格或逗号分隔，例如 <code>HKG NRT SIN KIX</code>。');
		o.default = 'HKG NRT SIN KIX';

		o = s.option(form.Flag, 'strict_colo', '严格机房过滤（剔除绕美/远端机房）',
			'开启后仅保留上方列表内的近点机房，彻底杜绝绕美 LAX/SJC 慢速节点混入。');
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'max_ttfb_ms', '最大允许 TTFB 首字节延迟 (ms)');
		o.datatype = 'uinteger';
		o.default = '1200';

		o = s.option(form.Value, 'min_valid', 'Fail-Safe 熔断门槛（最少达标 IP 数）',
			'若本轮达标 IP 少于此数（例如宽带临时抖动），将自动放弃覆盖、保留上次稳定配置。');
		o.datatype = 'range(1,20)';
		o.default = '3';

		o = s.option(form.Value, 'top_n', '排行榜与 KV 同步保留条数 (Top N)');
		o.datatype = 'range(1,20)';
		o.default = '5';

		o = s.option(form.Value, 'timeout_sec', '单 IP 探测超时 (秒)');
		o.datatype = 'range(2,15)';
		o.default = '5';

		o = s.option(form.Value, 'concurrency', '并发探测数',
			'N1 / ARM 路由器建议设为 4~8，约 5~10 秒即可测完整个候选池。');
		o.datatype = 'range(1,16)';
		o.default = '6';

		o = s.option(form.Value, 'doh_url', 'DoH JSON 解析地址',
			'用于将候选域名解析为真实公网 IPv4，绕过 OpenClash Fake-IP（198.18.x.x）。');
		o.default = 'https://223.5.5.5/resolve';

		o = s.option(form.Value, 'oc_api_url', 'OpenClash / Mihomo 面板 API 地址',
			'测完后调用此接口实现 0 秒无感热重载，无需重启 OpenClash。');
		o.default = 'http://127.0.0.1:9090';

		o = s.option(form.Value, 'oc_api_secret', 'OpenClash 面板 API 密钥 (Secret)');
		o.password = true;

		o = s.option(form.DynamicList, 'candidates', '候选 IP 与企业高优域名池',
			'支持直接填 IPv4 地址或高优域名（如 <code>visa.com</code>、<code>www.visa.com.hk</code>），域名每次自动经 DoH 动态解析最新 IP。');

		return m.render();
	}
});
