# CFnew (`core-only 2026.10.17.2`) 全协议 × 全配置北京联通深度实测报告

> **测试日期**：2026-12-29（UTC+8，下午非晚高峰 / 傍晚前时段）  
> **宽带环境**：北京联通家宽 `AS4837` PPPoE 物理直连  
> **服务端**：Cloudflare Workers 免费套餐，部署官方 `byJoey/cfnew` `core-only 2026.10.17.2`（`_worker.js` 官方 SHA-256 逐字节一致，兼容日期 `2026-01-20`，绑定 KV `C` 与自定义域名，WebSockets ON，SSL Full）  
> **客户端引擎**：ARM64 旁路由（斐讯 N1 / ImmortalWrt `k6.12`）实机运行 **`Mihomo Meta alpha-gbc76c13`** 与 **`sing-box 1.14.9`**，通过进程 `GID 65534` 命中 `nftables` `meta skgid 65534 return` 规则，**100% 绕过旁路由现有代理、直出物理宽带实测**（零代理套娃干扰）。

---

## 一、实测方法与严谨性保障

许多网络测速文章存在两个常见误差：① 在已挂全局代理的电脑上测优选 IP（实际测的是“代理服务器 → Cloudflare”而非“本地宽带 → Cloudflare”）；② 只看 ICMP Ping 延迟（Cloudflare 许多 IP 能 Ping 通但 TLS 握手超时或返回 HTTP 403）。

本次实测严格采用以下方法论：
1. **真实物理宽带直连**：在旁路由上通过 `os.setgid(65534)` 绕过 OpenClash 输出链，并经 `/cdn-cgi/trace` 二次核验 `ip=` 确认为本地联通公网 IP。
2. **真业务层端到端探测**：
   * 边缘入口测试直接对 `https://your-worker.example.com/` 发起 `curl --resolve` 完整 TCP + TLS + HTTP 200 + 正文 `hello` 校验，并读取真实落地机房 `colo=`；
   * 代理隧道测试通过独立隔离的 `Mihomo` 与 `sing-box` 监听本地 SOCKS5 端口，分流验证 **非 CF 站点直连**（Google 204、CacheFly 5MB、ip-api）与 **CF 托管站点 ProxyIP 回退**（`cloudflare.com/cdn-cgi/trace`、`speed.cloudflare.com` 3–5MB、ChatGPT、OpenAI API、Claude）；
   * UDP 与 XHTTP 协议通过原始二进制帧直连 Worker 端点验证协议栈真实行为。

---

## 二、边缘入口 IP 优选横评（23 个候选 IP / 域名）

### 2.1 第一梯队：实测落地香港 `HKG`（全部返回 HTTP 200 + `hello`）

| 排名 | 入口来源 / 类别 | 实测 Edge IP | TCP 握手 | TLS 握手 | TTFB 首字节 | 落地 PoP | 结论 |
| :-: | :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| 1 | CF Enterprise 段 #1 | `162.159.135.42` | **179 ms** | — | **657 ms** | `HKG` | 🟢 **首包最快** |
| 2 | `visa.com` #2 | `162.159.153.2` | **182 ms** | — | **659 ms** | `HKG` | 🟢 **极佳** |
| 3 | `www.visa.com.hk` #1 | `104.18.20.69` | **182 ms** | 453 ms | **663 ms** | `HKG` | 🟢 **极佳** |
| 4 | `visa.com` #1 | `162.159.152.2` | 204 ms | 482 ms | **679 ms** | `HKG` | 🟢 **吞吐最稳（冠军）** |
| 5 | `www.visa.com.hk` #2 | `104.18.21.69` | 185 ms | — | **680 ms** | `HKG` | 🟢 **极佳** |
| 6 | CF Enterprise 段 #2 | `162.159.136.42` | 261 ms | — | 749 ms | `HKG` | 🟢 可作备用 |

### 2.2 绕美 / 403 受限 / 超时对照组

| 入口来源 / 标签 | Edge IP | TCP | TLS | TTFB | HTTP | 落地 PoP | 实测诊断 |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| 默认域名解析 #2 | `172.67.167.235` | 241 ms | 673 ms | 1391 ms | 200 | `LAX` | 🔴 绕洛杉矶，后续实测仅 **`0.01 Mbps`** |
| 默认域名解析 #1 | `104.21.13.93` | 207 ms | 1700 ms | 2346 ms | 200 | 绕美 | 🔴 TLS 抖动严重 |
| 公共榜单样本 `104.16.78.173` | `104.16.78.173` | 200 ms | 606 ms | 1305 ms | 200 | 绕美 | 🟡 一般 |
| 公共榜单样本 `172.64.154.204` | `172.64.154.204` | 196 ms | 583 ms | 2368 ms | 200 | 绕美 | 🔴 慢 |
| `china-unicom.cname...` | `172.66.47.45` | 194 ms | 1921 ms | 2579 ms | 200 | `LAX` | 🔴 名义联通优选实测绕美 |
| `icook.hk` / `cf.090227.xyz` / `cdns.doon.eu.org` | `172.67.x` / `104.21.x` | 202–306 ms | 2364–2919 ms | 3734–3898 ms | 200 | `LAX` | 🔴 极慢 |
| `162.159.60.59` / `108.162.198.179` / `104.16.53.111` | — | 186–266 ms | 456–603 ms | 649–2257 ms | **403** | — | ❌ **CF SaaS/企业受限 IP，拒绝反代自有 Worker** |
| `shopify.com` / `visa.co.jp` / `bestcf.top` / `cu.877774.xyz` / `cloudflare.182682.xyz` / `104.16.51.111` / `198.41.208.167` | — | — | 超时 | 0 | **000** | — | ❌ 北京联通直连 TLS 握手失败 |

---

## 三、入站协议与传输模式深度对比（`wk=JP`）

使用 N1 实机 **`Mihomo alpha-gbc76c13`** 与 **`sing-box 1.14.9`** 横向测试全部协议：

| 序号 | 协议与配置 | Mihomo (OpenClash) | sing-box (HomeProxy) | Google 204（3 次） | 非 CF 出口 | 非 CF 5MB 吞吐 (CacheFly) | CF 5MB 吞吐 (ProxyIP) | 综合评定 |
| :-: | :--- | :---: | :---: | :---: | :--- | :---: | :---: | :--- |
| 1 | **VLESS-WS + ED=2560（默认 LAX `172.67`）** | ✅ | ✅ | `1271 ms`（1/3 超时） | — | `0.01 Mbps` | `0.01 Mbps` | ❌ 不可用 |
| 2 | **VLESS-WS + ED=2560（HKG `104.18.20.69`）** | ✅ | ✅ (`1090ms`) | `1131 ms`（3/3） | HK CF WARP | **`18.88 Mbps`** | `1.33 Mbps` | 🟢 直连极快 |
| 3 | **⭐ VLESS-WS + ED=2560（HKG `162.159.152.2`）** | ✅ | ✅ | **`947 ms`**（3/3） | HK CF WARP | **`18.65 Mbps`** | **`16.29 Mbps`** | 🏆 **全场最优** |
| 4 | **Trojan-WS + ED=2560（HKG `104.18.20.69`）** | ✅ | ✅ | `1301 ms`（3/3） | HK CF WARP | `16.27 Mbps` | `HTTP 403` | 🟡 延迟偏高且增加 Worker JS SHA-224 算力开销 |
| 5 | **VLESS-WS 无 ED (`ed=0`, HKG `104.18.20.69`)** | ✅ | ✅ | `1194 ms`（首包 `1393ms`） | HK CF WARP | `17.19 Mbps` | `15.29 Mbps` | 🟢 可用，首包略慢于 ED=2560 |
| 6 | **VLESS-XHTTP (`HTTP/2 stream-one`)** | ❌ 不支持 | ❌ 不支持 | 服务端返 `H2 200 / grpc` + `[0,0]` | — | — | — | ⚠️ 仅 Xray-core ≥24.11 客户端可用；且请求头不可手动附加 `content-type: application/grpc`（否则 CF 边缘返 403） |

### UDP 边界实测
* **UDP `53`（标准 DNS 查询 `google.com`）**：✅ 成功返回 `48 B` 完整 DNS 响应包（事务 ID 匹配），由 Worker 内部转 TCP 连 `8.8.4.4:53`。
* **UDP `443`（QUIC / 非 53 端口）**：❌ 立即断开（WebSocket `code=1005`），符合 Worker 源码硬限制。

---

## 四、出站 ProxyIP 地区矩阵（`wk` URL 参数覆盖实测）

通过 WebSocket `path` 附加 `/?wk=<地区>`（无需改 KV，单 Worker 可在客户端并存多地区节点）：

| `wk` 参数 | 实测 ProxyIP 出口 | 所属云商 / `ipquery` 风险 | CF 站延迟 / PoP | CF 站 3MB 吞吐 | ChatGPT | OpenAI API | GitHub | YouTube | Claude | 综合建议 |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| 默认 (`pp.xy.kg`) | 公共动态池 | 第三方公共池 | 偶发超时 | `6.91 Mbps` | ❌ 超时 | ❌ `403` | ✅ `200` | ✅ `204` (`1104ms`) | 🟡 `302` | 不稳定，勿留空 |
| `wk=HK` | `47.239.4.246` | Alibaba HK (`Risk=0, DC`) | `1106 ms` (`HKG`) | `4.27 Mbps` | ❌ `403` | ❌ `403` | ✅ `200` | ✅ `204` (`993ms`) | 🟡 `302` | HK 封 OpenAI |
| **`wk=JP` ⭐** | `140.238.50.134` | **Oracle JP** (`Risk=0, DC`) | `1510 ms` (`NRT`) | **`9.50 Mbps`** | ✅ **`200`** | ✅ **`401` 解锁** | ✅ **`200`** | ✅ **`204`** (`926ms`) | ❌ `403` | 🏆 **综合主力** |
| **`wk=KR` ⭐** | `140.245.70.145` | **Oracle KR** (`Risk=0, DC`) | **`1094 ms`** (`ICN`) | **`8.15 Mbps`** | ✅ **`200`** | ✅ **`401` 解锁** | ✅ **`200`** | ✅ **`204`** (`1122ms`) | ❌ `403` | 🏆 **低延迟冗余** |
| `wk=SG` | `101.32.239.42` | Tencent SG (`Risk=0, DC`) | `1148 ms` (`SIN`) | **`11.00 Mbps`** | ✅ **`200`** | ✅ **`401` 解锁** | ❌ `403` | ✅ **`204`** (`895ms`) | ❌ `403` | 吞吐最快，GitHub 易限流 |
| `wk=US` | `4.236.130.132` | Microsoft US (`Risk=0, DC`) | `1789 ms` (`IAD`) | **`0.02 Mbps`** | ✅ `200` | ✅ `401` | ✅ `200` | ✅ `204` (`917ms`) | ❌ `403` | ❌ 吞吐极差 |

---

## 五、Free CPU 保护与 KV 缓存实测发现

1. **KV 全球一致性与 30 秒本地缓存**：`_worker.js` 在每个边缘 Isolate 中对 KV 配置做 `30,000 ms` `WeakMap` 内存缓存，叠加 Cloudflare KV 跨区域最终一致性，修改配置（如开关 `freeCpu` 或更新 `yx` / `epi`）后通常需要等待 **30–60 秒**才会在全部边缘节点生效。
2. **面板订阅防空坑点**：若使用 `cfnew-panel` 生成订阅且手动填写了纯 IPv4 列表 `yx`，必须保持 **`epi=yes`**（仅关闭 `epd=no` 与 `egi=no`），否则面板会跳过自定义 IP 列表导致输出 `所有节点获取失败`。
3. **Free CPU 保护 (`freeCpu`)**：开启后单条连接上下行累计超过 `384 KiB` 或 `96` 个数据块即强制断开（WS code `1000`），仅适合极轻度网页防免费账号 `1102` 报错；常规备用场景建议保持 **`freeCpu=no`**。

---

## 六、最终推荐落地方案

* **OpenClash（N1 / 软路由）**：直接使用本仓库 `luci-app-cfedge` 插件自动生成并 0 秒热重载 `cfedge_worker.yaml`，采用 **`VLESS-WS + max-early-data: 2560 + HKG 优选 IP + wk=JP / KR / SG`** 3 节点组合；或使用配置好 `yx`（仅放实测 HKG IP）+ `wk=JP` + `epi=yes` + `epd=no` + `egi=no` 的面板订阅链接。
* **iOS 小飞机（Shadowrocket）/ v2rayNG**：直接导入同一套清洗后的 Base64 订阅链接，即可获得零废节点、全员 HKG 落地 + 日本 ProxyIP 解锁的 0 成本备用线路。
