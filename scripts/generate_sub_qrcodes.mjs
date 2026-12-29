#!/usr/bin/env node
/**
 * luci-app-cfedge — 100% 离线订阅链接与二维码归档文档生成器
 *
 * 每次部署完 VPS + 私有订阅 Worker 后运行一次，即可在本地离线生成：
 * - 6 张高清 PNG 二维码（iPhone Shadowrocket `sub://` + 安卓 FlClash/Clash）
 * - 1 份可直接归档保存的 Markdown 文档（all_subscriptions_and_qrcodes.md）
 * - 1 份双击浏览器即可直接扫码的离线网页（qrcodes_preview.html，单文件自包含）
 *
 * 用法示例：
 *   npm --prefix scripts install
 *   node scripts/generate_sub_qrcodes.mjs \
 *     --vps-name "GCP俄勒冈-直连" \
 *     --vps-sub "https://cdn.example.com/TOKEN/sub" \
 *     --vps-clash "https://cdn.example.com/TOKEN/clash" \
 *     --hub-url "https://sub.example.com/SUB_TOKEN" \
 *     --out "./output-qrcodes"
 */

import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
let QRCode;
try {
  QRCode = require("qrcode");
} catch {
  console.error("缺少依赖 qrcode，请先在本仓库根目录执行：npm --prefix scripts install");
  process.exit(1);
}

function parseArgs(argv) {
  const args = {
    vpsName: "GCP俄勒冈-直连",
    vpsSub: "",
    vpsClash: "",
    hubUrl: "",
    vpsAccelName: "VPS-CF加速",
    workersName: "CF-Workers",
    out: "./output-qrcodes"
  };

  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const v = argv[i + 1];
    switch (k) {
      case "--vps-name": args.vpsName = v; i++; break;
      case "--vps-sub": args.vpsSub = v; i++; break;
      case "--vps-clash": args.vpsClash = v; i++; break;
      case "--hub-url": args.hubUrl = v.replace(/\/+$/, ""); i++; break;
      case "--vps-accel-name": args.vpsAccelName = v; i++; break;
      case "--workers-name": args.workersName = v; i++; break;
      case "--out": args.out = v; i++; break;
      case "-h":
      case "--help":
        console.log(`用法:
  node scripts/generate_sub_qrcodes.mjs [选项]

选项:
  --vps-name <名称>         订阅 1 名称（默认: GCP俄勒冈-直连）
  --vps-sub <URL>           订阅 1 Shadowrocket/Base64 地址（可选）
  --vps-clash <URL>         订阅 1 Clash/FlClash 地址（可选）
  --hub-url <URL>           私有订阅 Worker 前缀，例如 https://sub.example.com/你的TOKEN（可选）
  --vps-accel-name <名称>   订阅 2 名称（默认: VPS-CF加速）
  --workers-name <名称>     订阅 3 名称（默认: CF-Workers）
  --out <目录>              输出目录（默认: ./output-qrcodes，已被 .gitignore 忽略防泄露）`);
        process.exit(0);
    }
  }
  return args;
}

function makeShadowrocketSubUri(url, remark) {
  const b64 = Buffer.from(url, "utf8").toString("base64");
  return `sub://${b64}?remark=${encodeURIComponent(remark)}`;
}

function escapeHtml(s) {
  return String(s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

async function main() {
  const cfg = parseArgs(process.argv.slice(2));
  if (!cfg.vpsSub && !cfg.vpsClash && !cfg.hubUrl) {
    console.error("请至少传入 --hub-url 或 --vps-sub / --vps-clash 参数（运行 --help 查看示例）。");
    process.exit(1);
  }

  const outDir = path.resolve(cfg.out);
  fs.mkdirSync(outDir, { recursive: true });

  const groups = [];

  if (cfg.vpsSub || cfg.vpsClash) {
    groups.push({
      id: "sub1_vps_direct",
      title: `订阅 1：${cfg.vpsName}`,
      desc: "纯净多协议直连订阅（Reality / AnyTLS / CF-WS，零公共优选垃圾节点）",
      srUrl: cfg.vpsSub || "",
      srRemark: cfg.vpsName,
      clashUrl: cfg.vpsClash || ""
    });
  }

  if (cfg.hubUrl) {
    groups.push({
      id: "sub2_vps_accel",
      title: `订阅 2：${cfg.vpsAccelName}`,
      desc: "路由器实测 Top 3 香港优选入口回源 VPS（出口仍为纯净 VPS IP，随路由器每周自动更新）",
      srUrl: `${cfg.hubUrl}/vps`,
      srRemark: cfg.vpsAccelName,
      clashUrl: `${cfg.hubUrl}/vps?target=clash`
    });
    groups.push({
      id: "sub3_cf_workers",
      title: `订阅 3：${cfg.workersName}`,
      desc: "0 元零 VPS 多国兜底合集（日/韩/新多国，随路由器每周自动更新，彻底脱离第三方面板）",
      srUrl: `${cfg.hubUrl}/workers`,
      srRemark: cfg.workersName,
      clashUrl: `${cfg.hubUrl}/workers?target=clash`
    });
  }

  const now = new Date().toISOString().replace("T", " ").slice(0, 19) + " UTC";
  const mdLines = [
    "# 个人核心订阅与离线二维码总览（私密勿外传）",
    "",
    `> **生成时间**：${now}（100% 本机离线生成，未经过任何第三方网站）`,
    "> **安全提醒**：本文档包含个人私有订阅链接与 Token，**切勿上传至 GitHub 或公开网盘**。",
    ""
  ];

  const htmlCards = [];

  for (const g of groups) {
    mdLines.push(`## ${g.title}`);
    mdLines.push("");
    mdLines.push(`- **定位说明**：${g.desc}`);
    if (g.srUrl) {
      mdLines.push("- **iPhone 小飞机（Shadowrocket）/ v2rayNG 订阅链接**：");
      mdLines.push("  ```text");
      mdLines.push(`  ${g.srUrl}`);
      mdLines.push("  ```");
    }
    if (g.clashUrl) {
      mdLines.push("- **安卓 FlClash / OpenClash 订阅链接**：");
      mdLines.push("  ```text");
      mdLines.push(`  ${g.clashUrl}`);
      mdLines.push("  ```");
    }
    mdLines.push("");

    const qrBlocksHtml = [];

    if (g.srUrl) {
      const srPayload = makeShadowrocketSubUri(g.srUrl, g.srRemark);
      const fname = `qr_${g.id}_sr.png`;
      const fpath = path.join(outDir, fname);
      await QRCode.toFile(fpath, srPayload, { width: 340, margin: 2, errorCorrectionLevel: "M" });
      const dataUrl = await QRCode.toDataURL(srPayload, { width: 320, margin: 2, errorCorrectionLevel: "M" });

      mdLines.push(`### 📱 iPhone 小飞机扫码（自动建组：\`${g.srRemark}\`）`);
      mdLines.push(`![${g.title} - Shadowrocket](./${fname})`);
      mdLines.push("");

      qrBlocksHtml.push(`
        <div class="qr-box">
          <div class="qr-label">📱 iPhone 小飞机 (Shadowrocket)</div>
          <img src="${dataUrl}" alt="${escapeHtml(g.title)} Shadowrocket QR" />
          <div class="url-line">${escapeHtml(g.srUrl)}</div>
        </div>`);
    }

    if (g.clashUrl) {
      const fname = `qr_${g.id}_clash.png`;
      const fpath = path.join(outDir, fname);
      await QRCode.toFile(fpath, g.clashUrl, { width: 340, margin: 2, errorCorrectionLevel: "M" });
      const dataUrl = await QRCode.toDataURL(g.clashUrl, { width: 320, margin: 2, errorCorrectionLevel: "M" });

      mdLines.push("### 🤖 安卓 FlClash / Clash 扫码");
      mdLines.push(`![${g.title} - Clash](./${fname})`);
      mdLines.push("");

      qrBlocksHtml.push(`
        <div class="qr-box">
          <div class="qr-label">🤖 安卓 FlClash / Clash</div>
          <img src="${dataUrl}" alt="${escapeHtml(g.title)} Clash QR" />
          <div class="url-line">${escapeHtml(g.clashUrl)}</div>
        </div>`);
    }

    mdLines.push("---");
    mdLines.push("");

    htmlCards.push(`
      <section class="card">
        <h2>${escapeHtml(g.title)}</h2>
        <p class="desc">${escapeHtml(g.desc)}</p>
        <div class="qr-grid">${qrBlocksHtml.join("\n")}</div>
      </section>`);
  }

  mdLines.push("> 💡 **使用小贴士**：Shadowrocket / v2rayNG 请保持 **关闭 Mux**；开启路由器端 `luci-app-cfedge` 定时任务后，手机端下拉刷新订阅即可永远同步家里宽带最新最优节点。");

  const mdPath = path.join(outDir, "all_subscriptions_and_qrcodes.md");
  fs.writeFileSync(mdPath, mdLines.join("\n") + "\n", "utf8");

  const htmlDoc = `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>个人核心订阅与离线二维码总览</title>
<style>
  body { font-family: system-ui, -apple-system, "Segoe UI", sans-serif; background: #0f172a; color: #e2e8f0; margin: 0; padding: 24px; }
  .wrap { max-width: 960px; margin: 0 auto; }
  h1 { font-size: 24px; margin: 0 0 8px; }
  .meta { color: #94a3b8; font-size: 13px; margin-bottom: 24px; }
  .card { background: #1e293b; border: 1px solid #334155; border-radius: 14px; padding: 20px; margin-bottom: 20px; }
  .card h2 { margin: 0 0 6px; font-size: 18px; color: #f8fafc; }
  .desc { margin: 0 0 16px; color: #cbd5e1; font-size: 14px; }
  .qr-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 16px; }
  .qr-box { background: #0f172a; border: 1px solid #334155; border-radius: 10px; padding: 14px; text-align: center; }
  .qr-label { font-weight: 600; font-size: 14px; margin-bottom: 10px; color: #38bdf8; }
  .qr-box img { width: 220px; height: 220px; background: #fff; padding: 8px; border-radius: 8px; }
  .url-line { margin-top: 10px; font-family: monospace; font-size: 11px; color: #94a3b8; word-break: break-all; background: #1e293b; padding: 8px; border-radius: 6px; text-align: left; }
</style>
</head>
<body>
  <div class="wrap">
    <h1>个人核心订阅与离线二维码总览（私密勿外传）</h1>
    <div class="meta">生成时间：${escapeHtml(now)} · 100% 本地离线生成 · 直接用手机扫码导入</div>
    ${htmlCards.join("\n")}
  </div>
</body>
</html>
`;
  const htmlPath = path.join(outDir, "qrcodes_preview.html");
  fs.writeFileSync(htmlPath, htmlDoc, "utf8");

  console.log(`[OK] 已离线生成订阅二维码归档目录: ${outDir}`);
  console.log(`  - Markdown 文档: ${mdPath}`);
  console.log(`  - 浏览器离线扫码页: ${htmlPath}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
