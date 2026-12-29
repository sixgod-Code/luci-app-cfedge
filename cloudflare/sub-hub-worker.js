/**
 * luci-app-cfedge — 零第三方依赖私有动态订阅 Worker（只读共享 KV）
 *
 * 作用：
 * 1. 直接读取路由器 luci-app-cfedge 自动同步到 Cloudflare KV (`C`, key="c") 中的最新优选 IP 列表 (`yx`)；
 * 2. 彻底告别第三方公共订阅转换面板，私钥/UUID 永不外泄；
 * 3. 为手机 Shadowrocket（小飞机）/ v2rayNG / FlClash 动态输出与路由器 1:1 对齐的两大干净订阅分组：
 *    - GET /<SUB_TOKEN>/vps           -> 「VPS-CF加速」Base64 订阅（?target=clash 输出 Clash YAML）
 *    - GET /<SUB_TOKEN>/workers       -> 「CF-Workers」多国合集 Base64 订阅（?target=clash 输出 Clash YAML）
 * 4. 任何未知路径或错误 Token 均返回 404，防止探测。
 */

const REGION_MAP = {
  JP: { flag: "🇯🇵", name: "日本" },
  KR: { flag: "🇰🇷", name: "韩国" },
  SG: { flag: "🇸🇬", name: "新加坡" },
  US: { flag: "🇺🇸", name: "美国" },
  HK: { flag: "🇭🇰", name: "香港" },
  DE: { flag: "🇩🇪", name: "德国" },
  NL: { flag: "🇳🇱", name: "荷兰" },
  GB: { flag: "🇬🇧", name: "英国" },
  UK: { flag: "🇬🇧", name: "英国" }
};

function safeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const maxLen = Math.max(a.length, b.length);
  let diff = a.length ^ b.length;
  for (let i = 0; i < maxLen; i++) {
    diff |= (a.charCodeAt(i) || 0) ^ (b.charCodeAt(i) || 0);
  }
  return diff === 0;
}

function toBase64Utf8(str) {
  const bytes = new TextEncoder().encode(str);
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin);
}

function parseYxEntries(yxStr, fallbackIps) {
  const out = [];
  const seen = new Set();
  if (typeof yxStr === "string" && yxStr.trim()) {
    for (const raw of yxStr.split(/[,\r\n]+/)) {
      const s = raw.trim();
      if (!s) continue;
      const hashIdx = s.indexOf("#");
      const addrPart = (hashIdx >= 0 ? s.slice(0, hashIdx) : s).trim();
      const tagPart = (hashIdx >= 0 ? s.slice(hashIdx + 1) : "").trim();
      const parts = addrPart.split(":");
      const ip = parts[0].trim();
      const port = parseInt(parts[1] || "443", 10) || 443;
      if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip) || seen.has(ip)) continue;
      seen.add(ip);
      const m = tagPart.match(/(港入|东入|阪入|新入|首入|台入|马入|洛入|硅入|西入|HG|NRT|KIX|SIN|ICN)/);
      out.push({ ip, port, ctag: m ? m[1] : "港入" });
    }
  }
  if (out.length === 0) {
    const fb = (fallbackIps || "162.159.152.2,162.159.135.42,104.18.20.69")
      .split(/[,\s]+/)
      .map((x) => x.trim())
      .filter(Boolean);
    return fb.map((ip) => ({ ip, port: 443, ctag: "港入" }));
  }
  return out;
}

function buildVlessUri({ uuid, ip, port, host, path, name }) {
  return `vless://${uuid}@${ip}:${port}?encryption=none&security=tls&sni=${host}&fp=chrome&type=ws&host=${host}&path=${encodeURIComponent(path)}#${encodeURIComponent(name)}`;
}

function buildClashYaml(nodes) {
  const lines = ["proxies:"];
  for (const n of nodes) {
    lines.push(`  - name: ${JSON.stringify(n.name)}`);
    lines.push("    type: vless");
    lines.push(`    server: ${n.ip}`);
    lines.push(`    port: ${n.port}`);
    lines.push(`    uuid: ${n.uuid}`);
    lines.push("    tls: true");
    lines.push(`    servername: ${n.host}`);
    lines.push("    client-fingerprint: chrome");
    lines.push("    udp: true");
    lines.push("    network: ws");
    lines.push("    ws-opts:");
    lines.push(`      path: ${JSON.stringify(n.clashPath)}`);
    if (n.earlyData > 0) {
      lines.push(`      max-early-data: ${n.earlyData}`);
      lines.push("      early-data-header-name: Sec-WebSocket-Protocol");
    }
    lines.push("      headers:");
    lines.push(`        Host: ${n.host}`);
  }
  return lines.join("\n") + "\n";
}

export default {
  async fetch(request, env) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Not Found", { status: 404 });
    }

    const url = new URL(request.url);
    const token = env.SUB_TOKEN || "";
    if (!token) return new Response("Not Found", { status: 404 });

    const segments = url.pathname.replace(/^\/+|\/+$/g, "").split("/");
    if (segments.length !== 2 || !safeEqual(segments[0], token)) {
      return new Response("Not Found", { status: 404 });
    }

    const mode = segments[1];
    if (mode !== "vps" && mode !== "workers") {
      return new Response("Not Found", { status: 404 });
    }

    let kvCfg = {};
    try {
      if (env.C) kvCfg = (await env.C.get("c", "json")) || {};
    } catch {}
    const entries = parseYxEntries(kvCfg.yx || "", env.FALLBACK_IPS);

    const target = (url.searchParams.get("target") || "").toLowerCase();
    const nodes = [];
    let title = "";

    if (mode === "vps") {
      title = env.VPS_TITLE || "VPS-CF加速";
      if (!env.VPS_HOST || !env.VPS_UUID) {
        return new Response("VPS module not configured", { status: 503 });
      }
      const count = parseInt(env.VPS_COUNT || "3", 10) || 3;
      const vpsName = env.VPS_NAME || "🇺🇸 VPS";
      for (let i = 0; i < Math.min(count, entries.length); i++) {
        const e = entries[i];
        nodes.push({
          name: `${vpsName}-CF(${e.ctag}优选${i + 1})`,
          ip: e.ip,
          port: e.port,
          uuid: env.VPS_UUID,
          host: env.VPS_HOST,
          uriPath: env.VPS_PATH || "/",
          clashPath: env.VPS_PATH || "/",
          earlyData: 0
        });
      }
    } else {
      title = env.CFW_TITLE || "CF-Workers";
      if (!env.CFW_HOST || !env.CFW_UUID) {
        return new Response("Workers module not configured", { status: 503 });
      }
      const regions = (env.CFW_REGIONS || "JP,KR,SG")
        .split(/[,\s]+/)
        .map((r) => r.trim().toUpperCase())
        .filter(Boolean);
      const perRegion = parseInt(env.CFW_PER_REGION || "3", 10) || 3;
      for (const reg of regions) {
        const meta = REGION_MAP[reg] || { flag: "🌐", name: reg };
        for (let i = 0; i < Math.min(perRegion, entries.length); i++) {
          const e = entries[i];
          nodes.push({
            name: `${meta.flag} ${meta.name}-CF(${e.ctag}优选${i + 1})`,
            ip: e.ip,
            port: e.port,
            uuid: env.CFW_UUID,
            host: env.CFW_HOST,
            uriPath: `/?wk=${reg}&ed=2560`,
            clashPath: `/?wk=${reg}`,
            earlyData: 2560
          });
        }
      }
    }

    const headers = {
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "Profile-Title": "base64:" + toBase64Utf8(title),
      "Profile-Update-Interval": "24"
    };

    if (target === "clash" || target === "mihomo") {
      headers["Content-Type"] = "text/yaml; charset=utf-8";
      return new Response(request.method === "HEAD" ? null : buildClashYaml(nodes), { status: 200, headers });
    }

    const rawList = nodes
      .map((n) =>
        buildVlessUri({
          uuid: n.uuid,
          ip: n.ip,
          port: n.port,
          host: n.host,
          path: n.uriPath,
          name: n.name
        })
      )
      .join("\n");
    headers["Content-Type"] = "text/plain; charset=utf-8";
    return new Response(request.method === "HEAD" ? null : toBase64Utf8(rawList), { status: 200, headers });
  }
};
