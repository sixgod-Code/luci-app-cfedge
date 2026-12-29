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
4. **⚡ CF Workers 兜底（模块 2）**：开启后填入 Worker 域名、UUID、出口国家（推荐 `JP KR SG`）、每国条数（`1~5` 可调），如需自动同步给手机小飞机，勾选 **同步回写 Worker KV** 并填管理路径即可。

---

## 在 OpenClash 主配置中挂载（一次配置，永久热重载）

在你的 OpenClash 主 YAML 的 `proxy-providers:` 下追加以下两段本地文件引用（按你开启的模块选加）：

```yaml
proxy-providers:
  VPS-CF优选:
    type: file
    path: "./proxy_provider/cfedge_vps.yaml"
    health-check:
      enable: true
      url: https://www.gstatic.com/generate_204
      expected-status: 204
      interval: 600
      timeout: 3000
      lazy: true

  CFnew-Workers:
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
