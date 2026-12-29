#!/bin/sh
# Automated test suite for luci-app-cfedge (mocked uci + curl, tests ranking, dual outputs, KV sync & Fail-Safe gate)
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[TEST 1] POSIX sh -n syntax checks..."
for f in \
	"${REPO_ROOT}/root/usr/lib/cfedge/cfedge.sh" \
	"${REPO_ROOT}/root/usr/bin/cfedge" \
	"${REPO_ROOT}/root/usr/libexec/rpcd/luci.cfedge" \
	"${REPO_ROOT}/root/etc/init.d/cfedge" \
	"${REPO_ROOT}/root/etc/uci-defaults/99-cfedge" \
	"${REPO_ROOT}/scripts/install.sh" \
	"${REPO_ROOT}/scripts/uninstall.sh"
do
	sh -n "$f"
done
echo "  PASS"

echo "[TEST 2] JSON manifest checks..."
python3 -c '
import json, sys
for p in sys.argv[1:]:
    with open(p, encoding="utf-8") as fh:
        json.load(fh)
' \
	"${REPO_ROOT}/root/usr/share/luci/menu.d/luci-app-cfedge.json" \
	"${REPO_ROOT}/root/usr/share/rpcd/acl.d/luci-app-cfedge.json"
echo "  PASS"

echo "[TEST 3] LuCI2 JS syntax checks..."
if command -v node >/dev/null 2>&1; then
	for f in "${REPO_ROOT}"/root/www/luci-static/resources/view/cfedge/*.js; do
		node --check "$f"
	done
	echo "  PASS"
else
	echo "  SKIP (node not installed)"
fi

# Create mock bin directory (mock uci & curl)
MOCK_BIN="${TMP_DIR}/bin"
mkdir -p "$MOCK_BIN" "${TMP_DIR}/state" "${TMP_DIR}/out"

cat > "${MOCK_BIN}/uci" <<'EOF'
#!/bin/sh
# Minimal UCI mock backed by env file
[ "${1:-}" = "-q" ] && shift
cmd="${1:-}"
key="${2:-}"
case "$cmd" in
	get)
		awk -F '=' -v k="$key" '$1 == k { print substr($0, length(k) + 2); exit }' "${MOCK_UCI_DB}"
		;;
	show)
		cat "${MOCK_UCI_SHOW}"
		;;
esac
EOF
chmod +x "${MOCK_BIN}/uci"

cat > "${MOCK_BIN}/mock_curl" <<'EOF'
#!/bin/sh
# Mock curl responding to DoH, /cdn-cgi/trace, Worker /, VPS /, and KV POST
resolve=""
url=""
method="GET"
data=""
write_fmt=""
for arg in "$@"; do
	case "$prev" in
		--resolve) resolve="$arg" ;;
		-X) method="$arg" ;;
		--data) data="$arg" ;;
		-w) write_fmt="$arg" ;;
	esac
	prev="$arg"
	case "$arg" in
		http://*|https://*) url="$arg" ;;
	esac
done

# DoH lookup
case "$url" in
	*resolve?name=visa.com*)
		printf '{"Answer":[{"data":"162.159.152.2"},{"data":"198.18.0.5"}]}'
		exit 0
		;;
esac

# KV sync POST (simulate first IP failing once if MOCK_KV_FAIL_FIRST_IP matches)
if [ "$method" = "POST" ]; then
	post_ip=$(printf '%s' "$resolve" | cut -d: -f3)
	if [ -n "${MOCK_KV_FAIL_IP:-}" ] && [ "$post_ip" = "$MOCK_KV_FAIL_IP" ]; then
		printf 'timeout\n__CODE__:000\n'
		exit 0
	fi
	printf '%s\n' "$data" > "${MOCK_KV_CAPTURE}"
	printf '%s\n' "$post_ip" > "${MOCK_KV_CAPTURE}.ip"
	printf '{"success":true}\n__CODE__:200\n'
	exit 0
fi

host=$(printf '%s' "$resolve" | cut -d: -f1)
ip=$(printf '%s' "$resolve" | cut -d: -f3)

# VPS secondary check
if [ "$host" = "vps.example.test" ]; then
	if [ "$ip" = "104.18.20.69" ]; then
		printf '403'
	else
		printf '404'
	fi
	exit 0
fi

# Trace check
case "$url" in
	*/cdn-cgi/trace)
		case "$ip" in
			162.159.135.42) printf 'ip=198.51.100.10\ncolo=HKG\n__META__:200:0.170:0.610\n' ;;
			162.159.152.2)  printf 'ip=198.51.100.10\ncolo=HKG\n__META__:200:0.190:0.650\n' ;;
			104.18.20.69)   printf 'ip=198.51.100.10\ncolo=HKG\n__META__:200:0.180:0.660\n' ;;
			104.18.21.69)   printf 'ip=198.51.100.10\ncolo=HKG\n__META__:200:0.185:0.690\n' ;;
			162.159.60.59)  printf 'ip=198.51.100.10\ncolo=HKG\n__META__:200:0.180:0.640\n' ;;
			172.67.167.235) printf 'ip=198.51.100.10\ncolo=LAX\n__META__:200:0.240:0.900\n' ;;
			*)              printf '__META__:000:0:0\n' ;;
		esac
		exit 0
		;;
	*/)
		if [ "$ip" = "162.159.60.59" ]; then
			printf 'Forbidden\n__CODE__:403\n'
		else
			printf 'hello\n__CODE__:200\n'
		fi
		exit 0
		;;
esac
EOF
chmod +x "${MOCK_BIN}/mock_curl"

export PATH="${MOCK_BIN}:${PATH}"
export CFEDGE_STATE_DIR="${TMP_DIR}/state"
export CFEDGE_LOG_FILE="${TMP_DIR}/cfedge.log"
export CFEDGE_PID_FILE="${TMP_DIR}/cfedge.pid"
export CFEDGE_LOCK_DIR="${TMP_DIR}/cfedge.lock"
export CFEDGE_CRON_FILE="${TMP_DIR}/crontab"
export CFEDGE_MOCK_CURL="${MOCK_BIN}/mock_curl"
export MOCK_UCI_DB="${TMP_DIR}/uci.db"
export MOCK_UCI_SHOW="${TMP_DIR}/uci.show"
export MOCK_KV_CAPTURE="${TMP_DIR}/kv.json"

cat > "$MOCK_UCI_SHOW" <<'EOF'
cfedge.gcp=vps
EOF

cat > "$MOCK_UCI_DB" <<EOF
cfedge.global.enabled=1
cfedge.global.bypass_proxy=0
cfedge.global.probe_host=edge.example.test
cfedge.global.expect_body=hello
cfedge.global.allowed_colos=HKG NRT SIN
cfedge.global.strict_colo=1
cfedge.global.max_ttfb_ms=1200
cfedge.global.min_valid=3
cfedge.global.top_n=5
cfedge.global.timeout_sec=3
cfedge.global.concurrency=4
cfedge.global.doh_url=https://223.5.5.5/resolve
cfedge.global.oc_api_url=
cfedge.global.candidates=162.159.135.42 104.18.20.69 104.18.21.69 162.159.60.59 172.67.167.235 visa.com
cfedge.vps_output.enabled=1
cfedge.vps_output.output_file=${TMP_DIR}/out/cfedge_vps.yaml
cfedge.vps_output.provider_name=VPS-CF加速
cfedge.vps_output.colo_tag_mode=cn
cfedge.vps_output.verify_vps_host=1
cfedge.gcp.enabled=1
cfedge.gcp.name_prefix=🇺🇸 GCP俄勒冈
cfedge.gcp.host=vps.example.test
cfedge.gcp.port=443
cfedge.gcp.uuid=11111111-1111-4111-8111-111111111111
cfedge.gcp.ws_path=/secretpath
cfedge.gcp.count=3
cfedge.gcp.fingerprint=chrome
cfedge.gcp.udp=1
cfedge.worker.enabled=1
cfedge.worker.host=edge.example.test
cfedge.worker.port=443
cfedge.worker.uuid=22222222-2222-4222-8222-222222222222
cfedge.worker.fingerprint=chrome
cfedge.worker.early_data=2560
cfedge.worker.regions=JP KR SG
cfedge.worker.per_region=3
cfedge.worker.name_prefix=CF
cfedge.worker.output_file=${TMP_DIR}/out/cfedge_worker.yaml
cfedge.worker.provider_name=CF-Workers
cfedge.worker.kv_sync_enabled=1
cfedge.worker.kv_admin_path=/admin123
cfedge.worker.kv_tag_prefix=🇯🇵 日本-CF
EOF

echo "[TEST 4] End-to-end probe, filtering, dual YAML output & KV failover sync..."
# Simulate #1 IP (162.159.135.42) failing KV POST -> must auto-failover to #2 IP (162.159.152.2)
MOCK_KV_FAIL_IP="162.159.135.42" sh "${REPO_ROOT}/root/usr/lib/cfedge/cfedge.sh" run

# Verify 403 IP (162.159.60.59), LAX IP (172.67.167.235), and Fake-IP (198.18.0.5) are excluded
grep -Fq "162.159.135.42" "${TMP_DIR}/state/results.json"
grep -Fq "162.159.152.2" "${TMP_DIR}/state/results.json"
! grep -Fq "162.159.60.59" "${TMP_DIR}/state/results.json"
! grep -Fq "172.67.167.235" "${TMP_DIR}/state/results.json"
! grep -Fq "198.18.0.5" "${TMP_DIR}/state/results.json"

# Module 1: VPS YAML must have 3 nodes with unified bracket PoP naming and skip 104.18.20.69 (403 on vps.example.test)
vps_cnt=$(grep -c '^[[:space:]]*-[[:space:]]*name:' "${TMP_DIR}/out/cfedge_vps.yaml")
[ "$vps_cnt" -eq 3 ]
grep -Fq 'name: "🇺🇸 GCP俄勒冈-CF(港入优选1)"' "${TMP_DIR}/out/cfedge_vps.yaml"
! grep -Fq "104.18.20.69" "${TMP_DIR}/out/cfedge_vps.yaml"
grep -Fq "104.18.21.69" "${TMP_DIR}/out/cfedge_vps.yaml"

# Module 2: Worker YAML must have 3 regions x 3 = 9 nodes with unified bracket PoP tag (港入优选N) and JP/KR/SG
worker_cnt=$(grep -c '^[[:space:]]*-[[:space:]]*name:' "${TMP_DIR}/out/cfedge_worker.yaml")
[ "$worker_cnt" -eq 9 ]
grep -Fq 'name: "🇯🇵 日本-CF(港入优选1)"' "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq 'name: "🇰🇷 韩国-CF(港入优选1)"' "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq 'name: "🇸🇬 新加坡-CF(港入优选1)"' "${TMP_DIR}/out/cfedge_worker.yaml"
! grep -Fq "HKG" "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq 'path: "/?wk=JP"' "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq 'path: "/?wk=KR"' "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq 'path: "/?wk=SG"' "${TMP_DIR}/out/cfedge_worker.yaml"
grep -Fq "max-early-data: 2560" "${TMP_DIR}/out/cfedge_worker.yaml"

# KV sync captured payload + verified failover to #2 IP
grep -Fq "162.159.135.42:443#🇯🇵 日本-CF(港入优选1)" "$MOCK_KV_CAPTURE"
[ "$(cat "${MOCK_KV_CAPTURE}.ip")" = "162.159.152.2" ]
# Atomic lock must be cleanly released after run
[ ! -d "$CFEDGE_LOCK_DIR" ]
echo "  PASS"

echo "[TEST 4b] Stale atomic lock auto-recovery..."
mkdir -p "$CFEDGE_LOCK_DIR"
printf '999999\n' > "$CFEDGE_PID_FILE"
sh "${REPO_ROOT}/root/usr/lib/cfedge/cfedge.sh" apply
[ ! -d "$CFEDGE_LOCK_DIR" ]
echo "  PASS"

echo "[TEST 5] Fail-Safe Gate preserves existing YAMLs when valid < min_valid..."
before_vps=$(cat "${TMP_DIR}/out/cfedge_vps.yaml")
before_worker=$(cat "${TMP_DIR}/out/cfedge_worker.yaml")
sed -i.bak 's/^cfedge.global.candidates=.*/cfedge.global.candidates=162.159.60.59 172.67.167.235/' "$MOCK_UCI_DB"
sh "${REPO_ROOT}/root/usr/lib/cfedge/cfedge.sh" run
[ "$(cat "${TMP_DIR}/out/cfedge_vps.yaml")" = "$before_vps" ]
[ "$(cat "${TMP_DIR}/out/cfedge_worker.yaml")" = "$before_worker" ]
grep -Fq "Fail-Safe 熔断触发" "${TMP_DIR}/cfedge.log"
echo "  PASS"

echo "[TEST 6] .ipk package build verification..."
python3 "${REPO_ROOT}/scripts/build_ipk.py" "${TMP_DIR}/dist"
test -s "${TMP_DIR}/dist/luci-app-cfedge_1.0.0-1_all.ipk"
echo "  PASS"

echo "[TEST 7] Private Subscription Worker (sub-hub-worker.js) unit tests..."
if command -v node >/dev/null 2>&1; then
	node --input-type=module - "${REPO_ROOT}/cloudflare/sub-hub-worker.js" <<'EOF'
import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";

const mod = await import(pathToFileURL(process.argv[2]).href);
const worker = mod.default;

const mockEnv = {
  SUB_TOKEN: "testtoken123",
  VPS_HOST: "vps.example.test",
  VPS_UUID: "11111111-1111-4111-8111-111111111111",
  VPS_PATH: "/wsdemo",
  VPS_NAME: "🇺🇸 GCP俄勒冈",
  VPS_COUNT: "3",
  CFW_HOST: "edge.example.test",
  CFW_UUID: "22222222-2222-4222-8222-222222222222",
  CFW_REGIONS: "JP,KR,SG",
  CFW_PER_REGION: "3",
  C: {
    async get() {
      return {
        yx: "104.18.20.69:443#🇯🇵 日本-CF(港入优选1),104.26.13.54:443#🇯🇵 日本-CF(东入优选2),104.26.12.54:443#🇯🇵 日本-CF(港入优选3)"
      };
    }
  }
};

// 1. Root / wrong token / POST method must return 404
const r404 = await worker.fetch(new Request("https://sub.example.test/"), mockEnv);
assert.equal(r404.status, 404);
const rPost = await worker.fetch(new Request("https://sub.example.test/testtoken123/vps", { method: "POST" }), mockEnv);
assert.equal(rPost.status, 404);

// 1b. HEAD request returns 200 with empty body and security headers
const rHead = await worker.fetch(new Request("https://sub.example.test/testtoken123/vps", { method: "HEAD" }), mockEnv);
assert.equal(rHead.status, 200);
assert.equal(rHead.headers.get("X-Robots-Tag"), "noindex, nofollow");
assert.equal(await rHead.text(), "");

// 2. /vps Base64 subscription -> 3 nodes with dynamic PoP tags
const rv = await worker.fetch(new Request("https://sub.example.test/testtoken123/vps"), mockEnv);
assert.equal(rv.status, 200);
const vLines = Buffer.from(await rv.text(), "base64").toString("utf8").trim().split("\n");
assert.equal(vLines.length, 3);
assert.ok(decodeURIComponent(vLines[0]).includes("🇺🇸 GCP俄勒冈-CF(港入优选1)"));
assert.ok(decodeURIComponent(vLines[1]).includes("🇺🇸 GCP俄勒冈-CF(东入优选2)"));

// 3. /workers Base64 subscription -> 9 nodes across JP/KR/SG
const rw = await worker.fetch(new Request("https://sub.example.test/testtoken123/workers"), mockEnv);
assert.equal(rw.status, 200);
const wLines = Buffer.from(await rw.text(), "base64").toString("utf8").trim().split("\n");
assert.equal(wLines.length, 9);
assert.ok(decodeURIComponent(wLines[0]).includes("🇯🇵 日本-CF(港入优选1)"));
assert.ok(decodeURIComponent(wLines[3]).includes("🇰🇷 韩国-CF(港入优选1)"));
assert.ok(decodeURIComponent(wLines[6]).includes("🇸🇬 新加坡-CF(港入优选1)"));

// 4. ?target=clash outputs valid Clash YAML
const rwc = await worker.fetch(new Request("https://sub.example.test/testtoken123/workers?target=clash"), mockEnv);
assert.equal(rwc.status, 200);
const yamlTxt = await rwc.text();
assert.ok(yamlTxt.startsWith("proxies:\n"));
assert.ok(yamlTxt.includes("max-early-data: 2560"));
console.log("  Worker unit tests verified OK (404 / vps 3 / workers 9 / clash YAML)");
EOF
	echo "  PASS"
else
	echo "  SKIP (node not installed)"
fi

echo "[TEST 8] Offline QR code & subscription doc generator..."
if command -v node >/dev/null 2>&1 && [ -d "${REPO_ROOT}/scripts/node_modules/qrcode" ]; then
	node "${REPO_ROOT}/scripts/generate_sub_qrcodes.mjs" \
		--vps-name "GCP俄勒冈-直连" \
		--vps-sub "https://vps.example.test/tok/sub" \
		--vps-clash "https://vps.example.test/tok/clash" \
		--hub-url "https://sub.example.test/subtok123" \
		--out "${TMP_DIR}/qr_out"
	test -s "${TMP_DIR}/qr_out/all_subscriptions_and_qrcodes.md"
	test -s "${TMP_DIR}/qr_out/qrcodes_preview.html"
	test -s "${TMP_DIR}/qr_out/qr_sub1_vps_direct_sr.png"
	test -s "${TMP_DIR}/qr_out/qr_sub1_vps_direct_clash.png"
	test -s "${TMP_DIR}/qr_out/qr_sub2_vps_accel_sr.png"
	test -s "${TMP_DIR}/qr_out/qr_sub2_vps_accel_clash.png"
	test -s "${TMP_DIR}/qr_out/qr_sub3_cf_workers_sr.png"
	test -s "${TMP_DIR}/qr_out/qr_sub3_cf_workers_clash.png"
	echo "  PASS"
else
	echo "  SKIP (node or scripts/node_modules/qrcode not installed)"
fi

echo "ALL TESTS PASSED!"
