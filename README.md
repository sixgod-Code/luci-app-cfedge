# luci-app-cfedge — OpenWrt / ImmortalWrt 极简原生 Cloudflare 边缘优选插件

> **全架构通用（`all` / `noarch`）· 仅 ~30 KB · 零 Go 二进制膨胀 · 零常驻内存占用 · 原生 LuCI2 JS（完美融入 Argon 主题）**

一个专为 **OpenWrt / ImmortalWrt 旁路由 + OpenClash（Mihomo）** 设计的纯原生可视化服务插件。把“零散的脚本 + 容易遗忘的定时任务”升级为标准系统服务：换路由、刷固件、迁设备时，装这 **1 个插件** 并在网页点点选选即可 100% 复现。

---

## 为什么做这个插件？

相比传统的 `CloudflareSpeedTest` 重型插件，本插件专门解决 4 个真实痛点：

1. **旁路由测速防污染**：内置 `nobody`（`GID 65534`）物理直连绕过 OpenClash / HomeProxy 透明代理，100% 测出你家宽带真实出口下的最优边缘 IP（告别走代理测出一堆假延迟）。
2. **真防 403 与真近点过滤**：不是只 ping 端口，而是直接校验你的目标域名（如 CFnew Worker 返回 `hello`），并解析 `/cdn-cgi/trace` 真实落地机房，**强制只留 `HKG / NRT / SIN` 等亚洲近点，自动剔除 403 SaaS 禁段与绕美 `LAX` 慢速 IP**。
3. **1 次测速，双模块解耦输出**：
   - **模块 1（🛡️ VPS 前置 CF 优选）**：给你的自建 VPS（如 GCP / Vultr `CF-WS`）套上 Top 3 最快香港 CF 入口，**入口走高速、出口仍是你的纯净 VPS IP**（独立输出 `cfedge_vps.yaml`）。
   - **模块 2（⚡ CF Workers 零 VPS 多国兜底）**：给你的 `cfnew` Worker 自动组合多国 ProxyIP（默认 `JP / KR / SG` × 每国 1~5 条可调），同时可选把 Top 5 自动回写 Worker KV，**让手机小飞机订阅永远同步家里宽带最新实测最优解**（独立输出 `cfedge_worker.yaml`）。
4. **0 秒无感热重载 + Fail-Safe 熔断保护**：
   - 写完节点文件直接调 Mihomo API 热重载对应 `proxy-provider`，**不重启 OpenClash、零断网**；
   - 若某晚宽带抖动导致达标 IP 少于门槛，**自动触发熔断、保留上次最稳旧配置**，绝不越更越差。

---

## 工作原理一览

```text
[路由器定时/手动：物理直连绕过代理跑 1 次优选测速 → 筛出本机宽带 Top 5 最稳近点 IP]
                                    │
            ┌───────────────────────┴───────────────────────┐
            ▼                                               ▼
  【模块 1：VPS 套盾优选】                        【模块 2：CF Workers 多国兜底】
   绑定自建 VPS (CF-WS)                            绑定 CFnew Worker (零 VPS)
   每台自动取 Top 3 优选 IP                        多国 (JP/KR/SG) × 每国可配条数
            │                                               │
            ▼                                               ▼
   生成 cfedge_vps.yaml                            生成 cfedge_worker.yaml
   + OpenClash 0 秒热重载                          + OpenClash 0 秒热重载
   （归入美国/AI 纯净分组）                         + (可选) 回写 Worker KV 给手机订阅
```

---

## 小白必读：两段话彻底搞懂底层原理（防遗忘备忘录）

很多人（包括刚上手时的我们自己）最容易把 **「VPS 套 CF 优选」** 和 **「直接搭 CF Workers」** 混为一谈，也搞不清为什么 CF Workers 里会出现“多个入口 IP”和“多个国家”。下面分成两段，用大白话彻底讲透，以后忘了回来看一眼立刻就能想起来：

### 段落一：VPS 套 CF 优选 vs 直连 VPS vs CF Workers——入口、出口与安全到底怎么回事？

1. **「CF 优选 IP」到底是什么？大家公用安全吗？**
   - Cloudflare 采用 Anycast（任播）网络，全球无数网站共享 CF 的官方入口 IP 段。所谓「优选 IP」，就是**从你家宽带出发，挑一个离你最近、晚高峰不堵车、直接落香港/日本等近点机房的 CF 高速入口匝道**。
   - **入口全网公用 ≠ 别人能用你的代理**：优选 IP 只是“大楼正门”，你的加密流量进门后，CF 会严格按你的域名（`SNI`/`Host`）路由到你的 VPS 或你的 Worker，再由你的 `UUID` 鉴权，别人根本进不去也蹭不到你的额度。
   - **为什么不能盲信网上的“每日公共优选订阅”？**：公共榜单大多从海外服务器或全国均值测出来的，对特定宽带（如北京联通）常常绕美（`0.01 Mbps`）或混入 403 SaaS 禁段；而 **CF 企业大客户高优段 + 本机路由器物理直连定期实测 + 熔断保护** 才是最稳解法。

2. **VPS 套 CF 优选（模块 1）流量怎么走？网站看到的 IP 会变吗？**
   - **直连 VPS**（`AnyTLS` / `Hy2` / `Reality`）：`你家 ──▶ 你的 VPS ──▶ 目标网站`（1 跳直达，平时速度最快、延迟最低，支持完整 UDP，是日常主力）。
   - **VPS 套 CF 优选**（`CF-WS`）：`你家 ──▶ CF 最快香港入口 ──▶ CF 骨干网 ──▶ 回源你的 VPS ──▶ 目标网站`。
   - **关键结论**：**套了 CF 优选后，目标网站（Google / Claude / ChatGPT）看到的依然是你自己 VPS 的纯净 IP，风控完全不变！** 它只换了“你家进门的那一跳”，所以当你的 VPS 直连晚高峰丢包、或者公网 IP 不幸被墙时，套上 3 个香港高优入口就能立刻救活且保住纯净出口；但它依然依赖你的 VPS 在线，并会消耗 VPS 流量。

3. **它和 CF Workers（模块 2）最本质的区别是什么？**
   - **模块 1（VPS 套盾）**：背后**有你自己的 VPS**，CF 只是前面加的一层免费加速盾；VPS 关机/销毁，它就跟着断。
   - **模块 2（CF Workers）**：**彻底没有 VPS**，代码直接跑在 Cloudflare 免费 Workers 上，0 元永久独立存活、不耗任何 VPS 流量，是 VPS 全停时的终极防失联备胎（缺点是出口为共享机房 IP，Claude 等高风控站容易弹盾）。

| 对比项 | 直连 VPS (`AnyTLS`/`Hy2`) | 模块 1：VPS 套 CF 优选 | 模块 2：CF Workers (`cfnew`) |
| :--- | :--- | :--- | :--- |
| **背后有没有 VPS** | 有 | 有 | **无（0 元纯 Serverless）** |
| **网站看到的出口 IP** | 你的独享纯净 VPS IP | **依然是你的独享纯净 VPS IP** | 共享香港 CF + 公共中转机 IP |
| **日常速度与协议** | 🏆 最快（支持全协议/UDP） | 偏稳（受 CF 免费 TCP/WS 限速） | 中等（仅 TCP + DNS UDP 53） |
| **最佳定位** | 日常满速主力 | VPS 直连炸线/被墙时的**纯净 IP 救命盾** | 彻底脱离 VPS 的 **0 元终极防失联兜底** |

---

### 段落二：直接搭在 CF Workers（`cfnew`）里的流量怎么走？为什么需要“多入口 + 多国家”？

连上 CF Workers 节点后，流量进了 Cloudflare 香港机房跑你的 Worker 代码，接下来会遇到一个 **「分叉路口」**——**访问不同网站，走的路不一样**：

```text
                        ┌─── 岔路 A（普通非 CF 网站：YouTube / Google / GitHub）
                        │    Worker 直接从香港 CF 出网！根本不绕日/韩/新
你家 ──▶ [① 优选入口 IP] ─┤    ▶ 网站看到你的 IP：香港 CF (104.28.x.x)，少绕一跳速度最快
本机宽带   进香港 CF 机房  │
           跑你的 Worker │
                        └─── 岔路 B（套了 CF 的网站：ChatGPT / OpenAI / 众多外网）
                             CF 官方禁止 Worker 直连自家网站，被迫拐弯借道外部中转机 (ProxyIP)：
                             ├─ 路径写 wk=JP ──▶ 拐去 [② 日本中转机] ──▶ ChatGPT（看到你在日本）
                             ├─ 路径写 wk=KR ──▶ 拐去 [② 韩国中转机] ──▶ ChatGPT（看到你在韩国）
                             └─ 路径写 wk=SG ──▶ 拐去 [② 新加坡中转机] ─▶ ChatGPT（看到你在新加坡）
```

1. **为什么会有「岔路 B」和国家参数（`wk=JP/KR/SG`）？**
   - Cloudflare 硬性规定**禁止自家 Worker 直接访问同样托管在 Cloudflare 上的网站**（如 ChatGPT），直接连会报错。
   - 所以 `cfnew` 采用「双出口」机制：访问普通网站直接从香港 CF 出去（快）；一旦遇到 CF 网站直连被拒，立刻自动拐弯把流量交给外部免费的公用中转机（ProxyIP）代转——而 **`wk=国家代码` 决定的就是拐去哪个国家的中转机**。
   - 选国家有讲究：`HK` 会被 OpenAI/ChatGPT 直接 403 封锁，`US` 绕美跨洋速度崩盘；实测综合最稳且解锁最好的铁三角是 **🇯🇵 日本 (`JP`) + 🇰🇷 韩国 (`KR`) + 🇸🇬 新加坡 (`SG`)**。

2. **“同国家 5 个优选 IP” vs “3 个国家 × 每国 N 个节点”有什么区别？**
   - **同国家（如全日本）× 5 个优选 IP**：只换了 **① 入口 IP**，没换 **② 拐弯国家**。能防某个入口 IP 晚高峰堵车，但如果哪天日本那台公用中转机挂了或被风控，5 个节点访问 ChatGPT 会一起失效。
   - **多国家（`JP / KR / SG`）× 每国 2~3 个优选 IP**：**入口 + 出口双保险**！入口堵车可自动切 IP，日本中转抽风还能秒切韩国或新加坡，且 OpenClash 会自动按国旗分进对应国家分组（不会污染 `美国` / `Claude` 分组）。

> 💡 **一句话速记**：  
> **看普通网站（Google/YouTube）** → `你家 → CF 优选入口 → 香港 CF 直出`；  
> **看 CF 网站（ChatGPT 等）** → `你家 → CF 优选入口 → 拐去日/韩/新中转机出网`；  
> 而本插件（`luci-app-cfedge`）做的事，就是每周走你家真实宽带把 **「① 优选入口 IP」** 自动维持在最优 Top 5，并一键同步给路由器与手机！
>
> 📊 想看上述结论背后的完整压测数据（23 边缘 IP × 6 协议模式 × 6 国 ProxyIP × UDP/Free CPU 实测）？请参阅：[北京联通全协议与 ProxyIP 深度实测报告](docs/CFNEW_BENCHMARK_REPORT.md)。

---

## 小白安装指南（兼容 ImmortalWrt `apk` 与 OpenWrt `opkg`）

### 方式一：通用一键安装（推荐，ImmortalWrt 25.12/SNAPSHOT 与 OpenWrt 23.05/24.10 全适用）

SSH 登录路由器后执行：

```sh
cd /tmp
curl -fL https://github.com/sixgod-Code/luci-app-cfedge/archive/refs/heads/main.tar.gz -o cfedge.tar.gz
tar -xzf cfedge.tar.gz
sh luci-app-cfedge-main/scripts/install.sh
rm -rf /tmp/cfedge.tar.gz /tmp/luci-app-cfedge-main
```

### 方式二：OpenWrt `opkg` 安装 `.ipk` 包（OpenWrt 23.05 / 24.10）

在 GitHub Actions 产物或 Releases 中下载 `luci-app-cfedge_1.0.0-1_all.ipk` 上传至路由器 `/tmp/`：

```sh
opkg install /tmp/luci-app-cfedge_1.0.0-1_all.ipk
```

### 方式三：放进 OpenWrt / ImmortalWrt 源码编译

本仓库自带标准 OpenWrt `Makefile`，直接放入 `package/luci-app-cfedge/` 并在 `make menuconfig` 的 `LuCI -> Applications` 中勾选 `luci-app-cfedge` 即可编译原生 `.apk` 或 `.ipk`。

### 干净卸载

```sh
# 保留 /etc/config/cfedge 配置文件卸载
sh scripts/uninstall.sh

# 连同配置与状态彻底清空
sh scripts/uninstall.sh --purge
```

---

## 网页配置指南（3 分钟上手）

安装完成后，刷新路由器网页后台，在左侧菜单进入 **`服务 → CF 边缘优选`**，共 4 个清爽标签页：

1. **📊 状态与排行**：看服务/模块状态、Top 5 优选 IP 排行榜（含机房 PoP 与实时延迟），点 **「🚀 立即测速并更新」** 即可当场实测并实时看日志。
2. **⚙️ 测速与定时**：
   - 勾选 **启用服务** 与 **启用定时自动优选**（默认 `30 5 * * 1`，每周一 05:30）；
   - 保持 **物理直连绕过 OpenClash (GID 65534)** 开启；
   - 填入 OpenClash 面板地址（默认 `http://127.0.0.1:9090`）与你的面板 Secret 密钥；
   - 按需调整优先机房（默认 `HKG NRT SIN KIX`）和候选 IP/域名池。
3. **🛡️ VPS 套盾优选（模块 1）**：开启后在表格添加你的 VPS 回源域名、UUID、WS 路径与前置条数（推荐 `3` 条）。
4. **⚡ CF Workers 兜底（模块 2）**：开启后填入 Worker 域名、UUID、出口国家（推荐 `JP KR SG`）、每国条数（`1~5` 可调）及实测入口机房标识（默认中文 **`港入 / 东入 / 新入`**，统一括号风格生成如 `🇯🇵 日本-CF(港入优选1)`、`🇺🇸 GCP俄勒冈-CF(港入优选1)`，100% 避开 OpenClash 地区正则串组），如需自动同步给手机小飞机，勾选 **同步回写 Worker KV** 并填管理路径即可。

---

## 在 OpenClash 主配置中挂载（一次配置，永久热重载）

在你的 OpenClash 主 YAML 的 `proxy-providers:` 下追加以下两段本地文件引用（按你开启的模块选加）：

```yaml
proxy-providers:
  VPS-CF加速:
    type: file
    path: "./proxy_provider/cfedge_vps.yaml"
    health-check:
      enable: true
      url: https://www.gstatic.com/generate_204
      expected-status: 204
      interval: 600
      timeout: 3000
      lazy: true

  CF-Workers:
    type: file
    path: "./proxy_provider/cfedge_worker.yaml"
    health-check:
      enable: true
      url: https://www.gstatic.com/generate_204
      expected-status: 204
      interval: 600
      timeout: 3000
      lazy: true
```

重启一次 OpenClash 加载这两个本地 `proxy-provider` 后，**以后每次定时或手动测速更新，插件都会自动调用 Mihomo API 0 秒热重载，再也不用重启 OpenClash！**

---

## 进阶：零第三方依赖私有手机订阅 Worker（让手机与路由器 1:1 同步三大分组）

如果你不想把自己的 UUID 交给 `cfnew.xy.kg` 等第三方公共订阅转换面板，且希望手机小飞机（Shadowrocket）或安卓 FlClash 里也能和路由器一样分成极其清爽的 **三大分组**：
1. **`VPS-直连`**（来自 VPS 自身纯净 3 协议订阅，见配套项目 [`vps-pure-proxy-deploy`](https://github.com/sixgod-Code/vps-pure-proxy-deploy)）
2. **`VPS-CF加速`**（3 条港入优选回源 VPS，随路由器自动更新）
3. **`CF-Workers`**（9 条日/韩/新三国合集，随路由器自动更新）

可以直接部署本仓库内置的 **~130 行只读私有订阅 Worker**：[`cloudflare/sub-hub-worker.js`](cloudflare/sub-hub-worker.js)（配套配置模板：[`cloudflare/wrangler.toml.example`](cloudflare/wrangler.toml.example)）。

### 原理（无需改路由器一行代码！）
- 路由器上的 `luci-app-cfedge` 开启 **「同步回写 Worker KV」** 后，每次测速都会把最新 Top 5 IP 与 `港入/东入/新入` 标签自动写入 Cloudflare KV；
- 私有订阅 Worker **只读绑定同一份 KV**，动态实时吐出手机订阅（任何未带正确密钥路径的请求一律返回 `404`）：
  - `https://你的订阅域/<SUB_TOKEN>/vps` → 小飞机 Base64（加 `?target=clash` 输出 Clash YAML）
  - `https://你的订阅域/<SUB_TOKEN>/workers` → 小飞机 Base64（加 `?target=clash` 输出 Clash YAML）

### 3 分钟小白部署步骤（Cloudflare 网页端零命令行）
1. 在 Cloudflare 控制台新建一个免费 Worker，将 [`cloudflare/sub-hub-worker.js`](cloudflare/sub-hub-worker.js) 全选粘贴并部署；
2. 进入该 Worker 的 **Settings → Bindings**：
   - 添加 **KV Namespace**，变量名填 `C`，选中与 `cfnew` 相同的 KV 命名空间；
   - 按 [`cloudflare/wrangler.toml.example`](cloudflare/wrangler.toml.example) 添加环境变量与加密 Secret（`SUB_TOKEN`、`VPS_HOST/UUID/PATH/NAME/COUNT`、`CFW_HOST/UUID/REGIONS/PER_REGION`）；
3. 绑定一个自定义子域名（如 `sub.your-domain.example.com`），即可在 Shadowrocket / FlClash 中直接导入上述两条永久免费私有订阅！

### 一键离线生成全套订阅文档 + 二维码（部署完直接出归档！）

本仓库内置了 **100% 离线二维码与交接文档生成脚本** [`scripts/generate_sub_qrcodes.mjs`](scripts/generate_sub_qrcodes.mjs)，每次部署或换域完成后跑一行命令，即可在本地生成 **6 张离线 PNG 二维码 + 1 份 Markdown 归档文档 + 1 份双击浏览器直接扫码的 `qrcodes_preview.html`**（输出目录默认已被 `.gitignore` 忽略，防误提交泄露）：

```bash
# 首次安装轻量 qrcode 依赖（仅本机运行，路由器不需要）
npm --prefix scripts install

# 一键离线生成三大订阅文档与全套二维码（替换成你自己的链接）
node scripts/generate_sub_qrcodes.mjs \
  --vps-name "GCP俄勒冈-直连" \
  --vps-sub "https://cdn.your-vps.example.com/YOUR_VPS_TOKEN/sub" \
  --vps-clash "https://cdn.your-vps.example.com/YOUR_VPS_TOKEN/clash" \
  --hub-url "https://sub.your-domain.example.com/YOUR_SUB_TOKEN" \
  --out "./output-qrcodes"
```

> 💡 **小飞机订阅二维码编码原理（备忘）**：
> - **iPhone Shadowrocket（小飞机）** 扫码自动建组格式：`sub://<订阅链接的 Base64>?remark=<URL 编码后的分组名>`；
> - **安卓 FlClash / Clash** 直接把原始 `https://...clash` 订阅链接做成二维码即可扫描导入。

---

## 命令行调试与本地开发测试

```sh
# 在路由器上手动执行
cfedge run         # 立即执行完整测速 + 生成双 YAML + 热重载 + KV 同步
cfedge apply       # 不重测，按现有 Top 排行重新生成 YAML 并热重载
cfedge status      # 查看 JSON 格式当前状态
cfedge cron        # 重新同步 /etc/crontabs/root 定时任务

# 在开发机运行全量自动化测试（语法 + Mock E2E + Fail-Safe 熔断 + .ipk 打包）
sh tests/test_cfedge.sh
```

## License

MIT License
