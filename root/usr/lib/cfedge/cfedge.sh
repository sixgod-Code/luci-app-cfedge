#!/bin/sh
# luci-app-cfedge core engine (POSIX sh, zero Python dependency)
# Supports: Beijing/ISP direct probing (bypassing OpenClash/HomeProxy via nobody GID 65534),
# PoP filtering, anti-403 Worker/SaaS checks, Fail-Safe guard, dual decoupled YAML outputs
# (Module 1: VPS CF Preferred / Module 2: CF Workers Multi-Region), Mihomo 0-sec hot reload,
# and optional CFnew Worker KV synchronization.

set -u

STATE_DIR="${CFEDGE_STATE_DIR:-/etc/cfedge}"
RESULTS_FILE="${STATE_DIR}/results.json"
LOG_FILE="${CFEDGE_LOG_FILE:-/tmp/cfedge.log}"
PID_FILE="${CFEDGE_PID_FILE:-/var/run/cfedge.pid}"
LOCK_DIR="${CFEDGE_LOCK_DIR:-/var/run/cfedge.lock}"
CRON_FILE="${CFEDGE_CRON_FILE:-/etc/crontabs/root}"
CRON_TAG="#luci-app-cfedge"

now_str() {
	date '+%Y-%m-%d %H:%M:%S'
}

log_msg() {
	local level="$1"
	shift
	local line
	line="[$(now_str)] [$level] $*"
	mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
	printf '%s\n' "$line" >> "$LOG_FILE"
	# Keep log compact (max 300 lines) to save tmpfs memory
	if [ -f "$LOG_FILE" ]; then
		local lines
		lines=$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)
		if [ "$lines" -gt 350 ]; then
			tail -n 250 "$LOG_FILE" > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
		fi
	fi
}

uci_get() {
	local key="$1"
	local def="${2:-}"
	local val
	val=$(uci -q get "cfedge.${key}" 2>/dev/null || true)
	if [ -n "$val" ]; then
		printf '%s' "$val"
	else
		printf '%s' "$def"
	fi
}

json_escape() {
	printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\r\n'
}

url_encode() {
	[ -z "${1:-}" ] && return 0
	if command -v hexdump >/dev/null 2>&1; then
		printf '%s' "$1" | hexdump -v -e '/1 " %02X"' | sed 's/ /%/g'
	elif command -v od >/dev/null 2>&1; then
		printf '%s' "$1" | od -An -tx1 -v | tr -s ' \n' ' ' | sed 's/^ //; s/ $//; s/ /%/g; s/^/%/' | tr 'a-f' 'A-F'
	else
		printf '%s' "$1"
	fi
}

region_label() {
	case "$1" in
		JP) printf '🇯🇵 日本' ;;
		KR) printf '🇰🇷 韩国' ;;
		SG) printf '🇸🇬 新加坡' ;;
		US) printf '🇺🇸 美国' ;;
		HK) printf '🇭🇰 香港' ;;
		DE) printf '🇩🇪 德国' ;;
		NL) printf '🇳🇱 荷兰' ;;
		SE) printf '🇸🇪 瑞典' ;;
		FI) printf '🇫🇮 芬兰' ;;
		GB|UK) printf '🇬🇧 英国' ;;
		TW) printf '🇹🇼 台湾' ;;
		*) printf '🌐 %s' "$1" ;;
	esac
}

# Format measured Cloudflare PoP code into regex-safe entry label (zero collision with OpenClash region filters)
format_colo_tag() {
	local colo="$1"
	local mode="${2:-cn}"
	[ "$mode" = "none" ] && return 0
	[ -z "$colo" ] && return 0
	if [ "$mode" = "code" ]; then
		case "$colo" in
			HKG) printf 'HG' ;;
			*) printf '%s' "$colo" ;;
		esac
		return 0
	fi
	# Default: cn (single-char + 入, verified zero collision with 香港/广港/东京/新加坡/美国 regexes)
	case "$colo" in
		HKG) printf '港入' ;;
		NRT) printf '东入' ;;
		KIX) printf '阪入' ;;
		SIN) printf '新入' ;;
		ICN) printf '首入' ;;
		TPE) printf '台入' ;;
		KUL) printf '马入' ;;
		LAX) printf '洛入' ;;
		SJC) printf '硅入' ;;
		SEA) printf '西入' ;;
		*) printf '%s' "$colo" ;;
	esac
}

is_ipv4() {
	printf '%s' "$1" | awk -F '.' '
		NF == 4 {
			ok = 1
			for (i = 1; i <= 4; i++) {
				if ($i !~ /^[0-9]+$/ || $i + 0 > 255) ok = 0
			}
			if (ok) exit 0
		}
		{ exit 1 }
	'
}

is_public_ipv4() {
	case "$1" in
		127.*|10.*|0.*|169.254.*|192.168.*|198.18.*|198.19.*|224.*|240.*|255.*) return 1 ;;
		172.1[6-9].*|172.2[0-9].*|172.3[0-1].*) return 1 ;;
		*) is_ipv4 "$1" ;;
	esac
}

# Run curl directly or as nobody:nogroup (GID 65534) to bypass OpenClash/HomeProxy
run_curl() {
	if [ -n "${CFEDGE_MOCK_CURL:-}" ]; then
		"$CFEDGE_MOCK_CURL" "$@"
		return $?
	fi
	if [ "${BYPASS_PROXY:-1}" = "1" ] && [ "$(id -u)" = "0" ] && command -v start-stop-daemon >/dev/null 2>&1 && id nobody >/dev/null 2>&1; then
		start-stop-daemon -c nobody:nogroup -S -p /var/run/cfedge.never -x /usr/bin/curl -- "$@"
	else
		curl "$@"
	fi
}

is_running() {
	if [ -f "$PID_FILE" ]; then
		local pid
		pid=$(cat "$PID_FILE" 2>/dev/null || true)
		if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
			return 0
		fi
		rm -f "$PID_FILE"
		rmdir "$LOCK_DIR" 2>/dev/null || true
	fi
	return 1
}

acquire_lock() {
	mkdir -p "$(dirname "$LOCK_DIR")" "$(dirname "$PID_FILE")" 2>/dev/null || true
	if mkdir "$LOCK_DIR" 2>/dev/null; then
		printf '%d\n' "$$" > "$PID_FILE"
		return 0
	fi
	# Lock exists: check if owning PID is still alive; recover stale lock safely
	local pid
	pid=$(cat "$PID_FILE" 2>/dev/null || true)
	if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
		return 1
	fi
	rm -f "$PID_FILE"
	rmdir "$LOCK_DIR" 2>/dev/null || true
	if mkdir "$LOCK_DIR" 2>/dev/null; then
		printf '%d\n' "$$" > "$PID_FILE"
		return 0
	fi
	return 1
}

release_lock() {
	local pid
	pid=$(cat "$PID_FILE" 2>/dev/null || true)
	if [ "$pid" = "$$" ] || [ -z "$pid" ]; then
		rm -f "$PID_FILE"
		rmdir "$LOCK_DIR" 2>/dev/null || true
	fi
}

# Expand candidate list (IPv4s + DoH A-record resolution for domains)
collect_candidates() {
	local out_file="$1"
	local doh_url="$2"
	local tmp_raw="${out_file}.raw"
	: > "$tmp_raw"

	local raw_list
	raw_list=$(uci -q get cfedge.global.candidates 2>/dev/null || true)
	# Normalize whitespace / newlines
	for item in $raw_list; do
		item=$(printf '%s' "$item" | tr -d '\r' | sed 's/#.*//')
		[ -z "$item" ] && continue
		if is_public_ipv4 "$item"; then
			printf '%s\n' "$item" >> "$tmp_raw"
		else
			# Resolve via DoH JSON (bypasses Fake-IP 198.18.x.x)
			local resp ips
			resp=$(run_curl -s -m 5 -H "Accept: application/dns-json" "${doh_url}?name=${item}&type=A" 2>/dev/null || true)
			ips=$(printf '%s' "$resp" | grep -Eo '"data"[[:space:]]*:[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+"' | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' || true)
			for ip in $ips; do
				if is_public_ipv4 "$ip"; then
					printf '%s\n' "$ip" >> "$tmp_raw"
				fi
			done
		fi
	done

	sort -u "$tmp_raw" > "$out_file"
	rm -f "$tmp_raw"
}

colo_priority() {
	local colo="$1"
	local allowed="$2"
	local idx=1
	local norm
	norm=$(printf '%s' "$allowed" | tr ',' ' ')
	for c in $norm; do
		c=$(printf '%s' "$c" | tr 'a-z' 'A-Z')
		if [ "$c" = "$colo" ]; then
			printf '%d' "$idx"
			return 0
		fi
		idx=$((idx + 1))
	done
	printf '99'
}

probe_one_ip() {
	local ip="$1"
	local probe_host="$2"
	local expect_body="$3"
	local timeout_sec="$4"
	local allowed_colos="$5"
	local strict_colo="$6"
	local max_ttfb_ms="$7"
	local out_file="$8"

	local trace_out meta http_code tcp_s ttfb_s tcp_ms ttfb_ms colo client_ip
	trace_out=$(run_curl -s -m "$timeout_sec" \
		--resolve "${probe_host}:443:${ip}" \
		-w '\n__META__:%{http_code}:%{time_connect}:%{time_starttransfer}' \
		"https://${probe_host}/cdn-cgi/trace" 2>/dev/null || true)

	meta=$(printf '%s\n' "$trace_out" | grep '^__META__:' | tail -n 1)
	if [ -z "$meta" ]; then
		printf 'FAIL\t99\t99999\t99999\t%s\tNONE\t-\ttrace_timeout\n' "$ip" > "$out_file"
		return 0
	fi

	http_code=$(printf '%s' "$meta" | cut -d: -f2)
	tcp_s=$(printf '%s' "$meta" | cut -d: -f3)
	ttfb_s=$(printf '%s' "$meta" | cut -d: -f4)
	tcp_ms=$(awk -v v="$tcp_s" 'BEGIN { printf "%d", (v + 0) * 1000 }')
	ttfb_ms=$(awk -v v="$ttfb_s" 'BEGIN { printf "%d", (v + 0) * 1000 }')
	colo=$(printf '%s\n' "$trace_out" | sed -n 's/^colo=//p' | head -n 1 | tr -d '\r' | tr 'a-z' 'A-Z')
	client_ip=$(printf '%s\n' "$trace_out" | sed -n 's/^ip=//p' | head -n 1 | tr -d '\r')

	if [ "$http_code" != "200" ] || [ -z "$colo" ]; then
		printf 'FAIL\t99\t%s\t%s\t%s\t%s\t%s\ttrace_http_%s\n' "$ttfb_ms" "$tcp_ms" "$ip" "${colo:-NONE}" "${client_ip:--}" "$http_code" > "$out_file"
		return 0
	fi

	local rank
	rank=$(colo_priority "$colo" "$allowed_colos")
	if [ "$strict_colo" = "1" ] && [ "$rank" -ge 99 ]; then
		printf 'SKIP\t%s\t%s\t%s\t%s\t%s\t%s\tcolo_filtered\n' "$rank" "$ttfb_ms" "$tcp_ms" "$ip" "$colo" "${client_ip:--}" > "$out_file"
		return 0
	fi

	if [ "$ttfb_ms" -gt "$max_ttfb_ms" ] 2>/dev/null; then
		printf 'SKIP\t%s\t%s\t%s\t%s\t%s\t%s\tttfb_slow\n' "$rank" "$ttfb_ms" "$tcp_ms" "$ip" "$colo" "${client_ip:--}" > "$out_file"
		return 0
	fi

	# Anti-403 / SaaS subnet verification against probe_host root
	if [ "$probe_host" != "speed.cloudflare.com" ]; then
		local root_out root_code root_body
		root_out=$(run_curl -s -m "$timeout_sec" \
			--resolve "${probe_host}:443:${ip}" \
			-w '\n__CODE__:%{http_code}' \
			"https://${probe_host}/" 2>/dev/null || true)
		root_code=$(printf '%s\n' "$root_out" | sed -n 's/^__CODE__://p' | tail -n 1)
		root_body=$(printf '%s\n' "$root_out" | grep -v '^__CODE__:')

		if [ "$root_code" = "403" ] || [ -z "$root_code" ] || [ "$root_code" = "000" ]; then
			printf 'FAIL\t%s\t%s\t%s\t%s\t%s\t%s\troot_http_%s\n' "$rank" "$ttfb_ms" "$tcp_ms" "$ip" "$colo" "${client_ip:--}" "${root_code:-000}" > "$out_file"
			return 0
		fi
		if [ -n "$expect_body" ]; then
			if [ "$root_code" != "200" ] || ! printf '%s' "$root_body" | grep -Fq "$expect_body"; then
				printf 'FAIL\t%s\t%s\t%s\t%s\t%s\t%s\tbody_mismatch_%s\n' "$rank" "$ttfb_ms" "$tcp_ms" "$ip" "$colo" "${client_ip:--}" "$root_code" > "$out_file"
				return 0
			fi
		fi
	fi

	printf 'PASS\t%s\t%s\t%s\t%s\t%s\t%s\tok\n' "$rank" "$ttfb_ms" "$tcp_ms" "$ip" "$colo" "${client_ip:--}" > "$out_file"
}

verify_vps_ip() {
	local ip="$1"
	local host="$2"
	local timeout_sec="$3"
	local code
	code=$(run_curl -s -o /dev/null -m "$timeout_sec" \
		--resolve "${host}:443:${ip}" \
		-w '%{http_code}' \
		"https://${host}/" 2>/dev/null || echo "000")
	case "$code" in
		000|403|"") return 1 ;;
		*) return 0 ;;
	esac
}

reload_openclash_provider() {
	local provider_name="$1"
	local api_url api_secret enc_name http_code
	api_url=$(uci_get "global.oc_api_url" "http://127.0.0.1:9090")
	api_secret=$(uci_get "global.oc_api_secret" "")

	[ -z "$provider_name" ] && return 0
	[ -z "$api_url" ] && return 0

	enc_name=$(url_encode "$provider_name")
	if [ -n "$api_secret" ]; then
		http_code=$(curl -s -o /dev/null -m 5 -X PUT \
			-H "Authorization: Bearer ${api_secret}" \
			-w '%{http_code}' \
			"${api_url%/}/providers/proxies/${enc_name}" 2>/dev/null || echo "000")
	else
		http_code=$(curl -s -o /dev/null -m 5 -X PUT \
			-w '%{http_code}' \
			"${api_url%/}/providers/proxies/${enc_name}" 2>/dev/null || echo "000")
	fi

	if [ "$http_code" = "204" ] || [ "$http_code" = "200" ]; then
		log_msg "INFO" "OpenClash 热重载 provider [${provider_name}] 成功 (HTTP ${http_code})"
		return 0
	else
		log_msg "WARN" "OpenClash 热重载 provider [${provider_name}] 返回 HTTP ${http_code}（如尚未在主配置挂载该 provider 可忽略）"
		return 1
	fi
}

# Read ranked top IPs (one IP per line) from RESULTS_FILE
read_top_ips() {
	[ -f "$RESULTS_FILE" ] || return 0
	grep -Eo '"ip"[[:space:]]*:[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+"' "$RESULTS_FILE" | \
		grep -Eo '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' || true
}

# Read ranked top entries as "ip|colo" lines from RESULTS_FILE
read_top_entries() {
	[ -f "$RESULTS_FILE" ] || return 0
	awk '
	/"ip"[[:space:]]*:/ && /"colo"[[:space:]]*:/ {
		ip = $0; sub(/.*"ip"[[:space:]]*:[[:space:]]*"/, "", ip); sub(/".*/, "", ip)
		co = $0; sub(/.*"colo"[[:space:]]*:[[:space:]]*"/, "", co); sub(/".*/, "", co)
		if (ip != "") printf "%s|%s\n", ip, co
	}' "$RESULTS_FILE"
}

# Module 1: Generate VPS CF Preferred YAML
generate_vps_yaml() {
	local enabled out_file provider_name colo_mode verify_host timeout_sec
	enabled=$(uci_get "vps_output.enabled" "0")
	[ "$enabled" = "1" ] || return 0

	out_file=$(uci_get "vps_output.output_file" "/etc/openclash/proxy_provider/cfedge_vps.yaml")
	provider_name=$(uci_get "vps_output.provider_name" "VPS-CF加速")
	colo_mode=$(uci_get "vps_output.colo_tag_mode" "cn")
	verify_host=$(uci_get "vps_output.verify_vps_host" "1")
	timeout_sec=$(uci_get "global.timeout_sec" "5")

	local top_entries
	top_entries=$(read_top_entries)
	if [ -z "$top_entries" ]; then
		log_msg "WARN" "模块1 (VPS套盾): 无可用优选 IP，跳过写入"
		return 1
	fi

	local tmp_yaml="/tmp/cfedge_vps.$$.yaml"
	printf 'proxies:\n' > "$tmp_yaml"
	local total_nodes=0

	# Enumerate all config vps sections
	local sections sec
	sections=$(uci -q show cfedge 2>/dev/null | sed -n 's/^cfedge\.\([^.=]*\)=vps$/\1/p')
	for sec in $sections; do
		local v_en v_prefix v_host v_port v_uuid v_path v_count v_fp v_udp
		v_en=$(uci_get "${sec}.enabled" "0")
		[ "$v_en" = "1" ] || continue
		v_prefix=$(uci_get "${sec}.name_prefix" "🇺🇸 VPS")
		v_host=$(uci_get "${sec}.host" "")
		v_port=$(uci_get "${sec}.port" "443")
		v_uuid=$(uci_get "${sec}.uuid" "")
		v_path=$(uci_get "${sec}.ws_path" "/")
		v_count=$(uci_get "${sec}.count" "3")
		v_fp=$(uci_get "${sec}.fingerprint" "chrome")
		v_udp=$(uci_get "${sec}.udp" "1")

		if [ -z "$v_host" ] || [ -z "$v_uuid" ]; then
			log_msg "WARN" "模块1 (VPS套盾): 节点 [${sec}] 缺少 host 或 uuid，已跳过"
			continue
		fi

		local udp_bool="true"
		[ "$v_udp" = "0" ] && udp_bool="false"

		local idx=0 pair ip colo ctag node_name
		for pair in $top_entries; do
			[ "$idx" -ge "$v_count" ] && break
			ip=${pair%%|*}
			colo=${pair#*|}
			if [ "$verify_host" = "1" ]; then
				if ! verify_vps_ip "$ip" "$v_host" "$timeout_sec"; then
					log_msg "WARN" "模块1 (VPS套盾): IP ${ip} 对 ${v_host} 校验失败 (403/超时)，顺延下一个"
					continue
				fi
			fi
			idx=$((idx + 1))
			total_nodes=$((total_nodes + 1))
			ctag=$(format_colo_tag "$colo" "$colo_mode")
			if [ -n "$ctag" ]; then
				node_name="${v_prefix}-CF(${ctag}优选${idx})"
			else
				node_name="${v_prefix}-CF(优选${idx})"
			fi
			cat >> "$tmp_yaml" <<EOF
  - name: "$(json_escape "$node_name")"
    type: vless
    server: ${ip}
    port: ${v_port}
    uuid: ${v_uuid}
    tls: true
    servername: ${v_host}
    client-fingerprint: ${v_fp}
    udp: ${udp_bool}
    network: ws
    ws-opts:
      path: "$(json_escape "$v_path")"
      headers:
        Host: ${v_host}
EOF
		done
	done

	if [ "$total_nodes" -eq 0 ]; then
		rm -f "$tmp_yaml"
		log_msg "WARN" "模块1 (VPS套盾): 未生成任何有效节点，保留原文件不覆盖"
		return 1
	fi

	mkdir -p "$(dirname "$out_file")" 2>/dev/null || true
	mv "$tmp_yaml" "$out_file"
	log_msg "INFO" "模块1 (VPS套盾): 已原子写入 ${total_nodes} 条节点到 ${out_file}"
	reload_openclash_provider "$provider_name" || true
	return 0
}

# Module 2: Generate CF Workers Multi-Region YAML + Optional KV Sync
generate_worker_yaml_and_kv() {
	local enabled host port uuid fp ed regions per_region prefix colo_mode out_file provider_name
	enabled=$(uci_get "worker.enabled" "0")
	[ "$enabled" = "1" ] || return 0

	host=$(uci_get "worker.host" "")
	port=$(uci_get "worker.port" "443")
	uuid=$(uci_get "worker.uuid" "")
	fp=$(uci_get "worker.fingerprint" "chrome")
	ed=$(uci_get "worker.early_data" "2560")
	regions=$(uci_get "worker.regions" "JP KR SG")
	per_region=$(uci_get "worker.per_region" "3")
	prefix=$(uci_get "worker.name_prefix" "CF")
	colo_mode=$(uci_get "worker.colo_tag_mode" "cn")
	out_file=$(uci_get "worker.output_file" "/etc/openclash/proxy_provider/cfedge_worker.yaml")
	provider_name=$(uci_get "worker.provider_name" "CF-Workers")

	if [ -z "$host" ] || [ -z "$uuid" ]; then
		log_msg "WARN" "模块2 (Workers兜底): 缺少 host 或 uuid，跳过"
		return 1
	fi

	local top_entries
	top_entries=$(read_top_entries)
	if [ -z "$top_entries" ]; then
		log_msg "WARN" "模块2 (Workers兜底): 无可用优选 IP，跳过写入"
		return 1
	fi

	local tmp_yaml="/tmp/cfedge_worker.$$.yaml"
	printf 'proxies:\n' > "$tmp_yaml"
	local total_nodes=0
	local norm_regions reg
	norm_regions=$(printf '%s' "$regions" | tr ',' ' ')

	for reg in $norm_regions; do
		reg=$(printf '%s' "$reg" | tr 'a-z' 'A-Z')
		[ -z "$reg" ] && continue
		local rlabel flag rname
		rlabel=$(region_label "$reg")
		flag=$(printf '%s' "$rlabel" | awk '{print $1}')
		rname=$(printf '%s' "$rlabel" | awk '{print $2}')

		local idx=0 pair ip colo ctag node_name
		for pair in $top_entries; do
			[ "$idx" -ge "$per_region" ] && break
			ip=${pair%%|*}
			colo=${pair#*|}
			idx=$((idx + 1))
			total_nodes=$((total_nodes + 1))
			ctag=$(format_colo_tag "$colo" "$colo_mode")
			if [ -n "$ctag" ]; then
				node_name="${flag} ${rname}-${prefix}(${ctag}优选${idx})"
			else
				node_name="${flag} ${rname}-${prefix}(优选${idx})"
			fi
			cat >> "$tmp_yaml" <<EOF
  - name: "$(json_escape "$node_name")"
    type: vless
    server: ${ip}
    port: ${port}
    uuid: ${uuid}
    tls: true
    servername: ${host}
    client-fingerprint: ${fp}
    udp: true
    network: ws
    ws-opts:
      path: "/?wk=${reg}"
EOF
			if [ -n "$ed" ] && [ "$ed" -gt 0 ] 2>/dev/null; then
				cat >> "$tmp_yaml" <<EOF
      max-early-data: ${ed}
      early-data-header-name: Sec-WebSocket-Protocol
EOF
			fi
			cat >> "$tmp_yaml" <<EOF
      headers:
        Host: ${host}
EOF
		done
	done

	if [ "$total_nodes" -eq 0 ]; then
		rm -f "$tmp_yaml"
		log_msg "WARN" "模块2 (Workers兜底): 未生成任何有效节点，保留原文件不覆盖"
		return 1
	fi

	mkdir -p "$(dirname "$out_file")" 2>/dev/null || true
	mv "$tmp_yaml" "$out_file"
	log_msg "INFO" "模块2 (Workers兜底): 已原子写入 ${total_nodes} 条多国节点到 ${out_file}"
	reload_openclash_provider "$provider_name" || true

	# Optional: Sync Top N IPs to CFnew Worker KV `yx` for Shadowrocket/mobile subscription
	local kv_en kv_path kv_prefix top_n
	kv_en=$(uci_get "worker.kv_sync_enabled" "0")
	kv_path=$(uci_get "worker.kv_admin_path" "")
	kv_prefix=$(uci_get "worker.kv_tag_prefix" "🇯🇵 日本-CF")
	top_n=$(uci_get "global.top_n" "5")

	if [ "$kv_en" = "1" ] && [ -n "$kv_path" ]; then
		local clean_path="/${kv_path#/}"
		clean_path="${clean_path%/}"
		local yx_str="" try_ips="" idx=0 pair ip colo ctag entry
		for pair in $top_entries; do
			[ "$idx" -ge "$top_n" ] && break
			ip=${pair%%|*}
			colo=${pair#*|}
			idx=$((idx + 1))
			if [ "$idx" -le 3 ]; then
				try_ips="${try_ips} ${ip}"
			fi
			ctag=$(format_colo_tag "$colo" "$colo_mode")
			if [ -n "$ctag" ]; then
				entry="${ip}:${port}#${kv_prefix}(${ctag}优选${idx})"
			else
				entry="${ip}:${port}#${kv_prefix}(优选${idx})"
			fi
			if [ -z "$yx_str" ]; then
				yx_str="$entry"
			else
				yx_str="${yx_str},${entry}"
			fi
		done

		local payload resp http_code kv_ok=0 try_ip last_code="000"
		payload=$(printf '{"yx":"%s"}' "$(json_escape "$yx_str")")
		for try_ip in $try_ips; do
			resp=$(run_curl -s -m 10 -X POST \
				--resolve "${host}:443:${try_ip}" \
				-H "Content-Type: application/json; charset=utf-8" \
				--data "$payload" \
				-w '\n__CODE__:%{http_code}' \
				"https://${host}${clean_path}/api/config" 2>/dev/null || true)
			http_code=$(printf '%s\n' "$resp" | sed -n 's/^__CODE__://p' | tail -n 1)
			last_code="${http_code:-000}"
			if [ "$http_code" = "200" ] && printf '%s' "$resp" | grep -Fq '"success":true'; then
				kv_ok=1
				log_msg "INFO" "模块2 (KV同步): 已经由 ${try_ip} 将 Top ${idx} 优选 IP 写回 Worker KV (yx)，手机订阅已同步最新"
				break
			fi
			log_msg "WARN" "模块2 (KV同步): 经由 ${try_ip} 写回失败 (HTTP ${last_code})，自动顺延下一优选 IP..."
		done
		if [ "$kv_ok" -ne 1 ]; then
			log_msg "WARN" "模块2 (KV同步): 全部候选通道写回 Worker KV 失败 (最后 HTTP ${last_code})"
		fi
	fi

	return 0
}

write_results_json() {
	local status="$1"
	local probed="$2"
	local valid="$3"
	local probe_host="$4"
	local client_ip="$5"
	local sorted_pass_file="$6"
	local top_n="$7"

	mkdir -p "$STATE_DIR" 2>/dev/null || true
	local tmp_json="${RESULTS_FILE}.tmp.$$"
	local ts
	ts=$(now_str)

	{
		printf '{\n'
		printf '  "updated_at": "%s",\n' "$(json_escape "$ts")"
		printf '  "status": "%s",\n' "$(json_escape "$status")"
		printf '  "probe_host": "%s",\n' "$(json_escape "$probe_host")"
		printf '  "client_ip": "%s",\n' "$(json_escape "$client_ip")"
		printf '  "total_probed": %d,\n' "$probed"
		printf '  "total_valid": %d,\n' "$valid"
		printf '  "top": [\n'

		local count=0
		if [ -f "$sorted_pass_file" ]; then
			while IFS='	' read -r st rank ttfb tcp ip colo cip note; do
				[ "$st" = "PASS" ] || continue
				[ "$count" -ge "$top_n" ] && break
				count=$((count + 1))
				[ "$count" -gt 1 ] && printf ',\n'
				printf '    {"rank": %d, "ip": "%s", "colo": "%s", "tcp_ms": %d, "ttfb_ms": %d, "note": "%s"}' \
					"$count" "$(json_escape "$ip")" "$(json_escape "$colo")" "$tcp" "$ttfb" "$(json_escape "$note")"
			done < "$sorted_pass_file"
		fi
		printf '\n  ]\n'
		printf '}\n'
	} > "$tmp_json"

	mv "$tmp_json" "$RESULTS_FILE"
}

determine_probe_host() {
	local h
	h=$(uci_get "global.probe_host" "")
	[ -n "$h" ] && { printf '%s' "$h"; return 0; }
	h=$(uci_get "worker.host" "")
	[ -n "$h" ] && { printf '%s' "$h"; return 0; }
	local sections sec
	sections=$(uci -q show cfedge 2>/dev/null | sed -n 's/^cfedge\.\([^.=]*\)=vps$/\1/p')
	for sec in $sections; do
		if [ "$(uci_get "${sec}.enabled" "0")" = "1" ]; then
			h=$(uci_get "${sec}.host" "")
			[ -n "$h" ] && { printf '%s' "$h"; return 0; }
		fi
	done
	printf 'speed.cloudflare.com'
}

cmd_run() {
	if ! acquire_lock; then
		log_msg "WARN" "已有测速或同步任务正在运行 (PID $(cat "$PID_FILE" 2>/dev/null))，跳过重复触发"
		return 0
	fi
	trap 'rm -rf "/tmp/cfedge_work.$$" 2>/dev/null || true; release_lock' EXIT INT TERM

	BYPASS_PROXY=$(uci_get "global.bypass_proxy" "1")
	export BYPASS_PROXY

	local probe_host expect_body allowed_colos strict_colo max_ttfb_ms min_valid top_n timeout_sec concurrency doh_url
	probe_host=$(determine_probe_host)
	expect_body=$(uci_get "global.expect_body" "hello")
	allowed_colos=$(uci_get "global.allowed_colos" "HKG NRT SIN KIX")
	strict_colo=$(uci_get "global.strict_colo" "1")
	max_ttfb_ms=$(uci_get "global.max_ttfb_ms" "1200")
	min_valid=$(uci_get "global.min_valid" "3")
	top_n=$(uci_get "global.top_n" "5")
	timeout_sec=$(uci_get "global.timeout_sec" "5")
	concurrency=$(uci_get "global.concurrency" "6")
	doh_url=$(uci_get "global.doh_url" "https://223.5.5.5/resolve")

	log_msg "INFO" "===== 开始 CF 边缘优选测速 (host=${probe_host}, bypass=${BYPASS_PROXY}, colos=${allowed_colos}, max_ttfb=${max_ttfb_ms}ms) ====="

	local work_dir="/tmp/cfedge_work.$$"
	mkdir -p "$work_dir"
	local cand_file="${work_dir}/candidates.txt"
	collect_candidates "$cand_file" "$doh_url"

	local total_cand
	total_cand=$(wc -l < "$cand_file" 2>/dev/null || echo 0)
	if [ "$total_cand" -eq 0 ]; then
		log_msg "ERROR" "候选 IP 池为空，无法执行测速"
		return 1
	fi
	log_msg "INFO" "已解析去重候选 IP 共 ${total_cand} 个，开始并发探测 (并发=${concurrency})..."

	local active=0 idx=0 ip
	while IFS= read -r ip; do
		[ -z "$ip" ] && continue
		idx=$((idx + 1))
		probe_one_ip "$ip" "$probe_host" "$expect_body" "$timeout_sec" "$allowed_colos" "$strict_colo" "$max_ttfb_ms" "${work_dir}/r_${idx}.tsv" &
		active=$((active + 1))
		if [ "$active" -ge "$concurrency" ]; then
			wait
			active=0
		fi
	done < "$cand_file"
	wait

	local all_res="${work_dir}/all.tsv"
	local pass_res="${work_dir}/pass.tsv"
	cat "${work_dir}"/r_*.tsv > "$all_res" 2>/dev/null || : > "$all_res"

	# Sort passing results by (colo_rank ASC, ttfb_ms ASC, tcp_ms ASC)
	grep '^PASS	' "$all_res" | sort -t '	' -k2,2n -k3,3n -k4,4n > "$pass_res" || : > "$pass_res"

	local valid_count
	valid_count=$(wc -l < "$pass_res" 2>/dev/null || echo 0)
	local detected_cip
	detected_cip=$(awk -F '\t' '$7 != "-" && $7 != "" { print $7; exit }' "$all_res")
	[ -z "$detected_cip" ] && detected_cip="unknown"

	log_msg "INFO" "探测完成：共测 ${total_cand} 个，达标 ${valid_count} 个，本机实测出口 IP=${detected_cip}"

	# Fail-Safe Gate
	if [ "$valid_count" -lt "$min_valid" ]; then
		log_msg "WARN" "Fail-Safe 熔断触发：达标 IP 仅 ${valid_count} 个（低于门槛 ${min_valid} 个），保留上次稳定配置不覆盖！"
		# Preserve existing results.json top list if present; only write if none exists yet
		if [ ! -f "$RESULTS_FILE" ]; then
			write_results_json "guard_triggered" "$total_cand" "$valid_count" "$probe_host" "$detected_cip" "$pass_res" "$top_n"
		fi
		rm -rf "$work_dir"
		return 0
	fi

	write_results_json "ok" "$total_cand" "$valid_count" "$probe_host" "$detected_cip" "$pass_res" "$top_n"

	# Log Top N summary
	local shown=0
	while IFS='	' read -r st rank ttfb tcp ip colo cip note; do
		shown=$((shown + 1))
		[ "$shown" -gt "$top_n" ] && break
		log_msg "INFO" "  #${shown} ${ip}  [${colo}]  TCP=${tcp}ms  TTFB=${ttfb}ms"
	done < "$pass_res"

	generate_vps_yaml || true
	generate_worker_yaml_and_kv || true

	rm -rf "$work_dir"
	log_msg "INFO" "===== 本轮优选与同步全部完成 ====="
	return 0
}

cmd_apply() {
	if ! acquire_lock; then
		log_msg "WARN" "已有测速或同步任务正在运行 (PID $(cat "$PID_FILE" 2>/dev/null))，跳过重复重生成"
		return 0
	fi
	trap 'release_lock' EXIT INT TERM
	BYPASS_PROXY=$(uci_get "global.bypass_proxy" "1")
	export BYPASS_PROXY
	log_msg "INFO" "按现有优选结果重新生成节点文件并热重载..."
	generate_vps_yaml || true
	generate_worker_yaml_and_kv || true
	return 0
}

cmd_reload_oc() {
	local p1 p2
	p1=$(uci_get "vps_output.provider_name" "VPS-CF加速")
	p2=$(uci_get "worker.provider_name" "CF-Workers")
	[ "$(uci_get "vps_output.enabled" "0")" = "1" ] && reload_openclash_provider "$p1" || true
	[ "$(uci_get "worker.enabled" "0")" = "1" ] && reload_openclash_provider "$p2" || true
	return 0
}

cmd_cron() {
	local en cron_en sched
	en=$(uci_get "global.enabled" "0")
	cron_en=$(uci_get "global.cron_enabled" "1")
	sched=$(uci_get "global.cron_schedule" "30 5 * * 1")

	mkdir -p "$(dirname "$CRON_FILE")" 2>/dev/null || true
	touch "$CRON_FILE"

	local tmp_cron="/tmp/cfedge_cron.$$"
	grep -Fv "$CRON_TAG" "$CRON_FILE" > "$tmp_cron" || true

	if [ "$en" = "1" ] && [ "$cron_en" = "1" ] && [ -n "$sched" ]; then
		printf '%s /usr/bin/cfedge run >/dev/null 2>&1 %s\n' "$sched" "$CRON_TAG" >> "$tmp_cron"
	fi

	if ! cmp -s "$CRON_FILE" "$tmp_cron" 2>/dev/null; then
		mv "$tmp_cron" "$CRON_FILE"
		/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1 || true
	else
		rm -f "$tmp_cron"
	fi
}

cmd_cron_remove() {
	[ -f "$CRON_FILE" ] || return 0
	local tmp_cron="/tmp/cfedge_cron.$$"
	grep -Fv "$CRON_TAG" "$CRON_FILE" > "$tmp_cron" || true
	if ! cmp -s "$CRON_FILE" "$tmp_cron" 2>/dev/null; then
		mv "$tmp_cron" "$CRON_FILE"
		/etc/init.d/cron reload >/dev/null 2>&1 || /etc/init.d/cron restart >/dev/null 2>&1 || true
	else
		rm -f "$tmp_cron"
	fi
}

cmd_status() {
	local running=0
	is_running && running=1
	local en cron_en sched vps_en worker_en kv_en vps_file worker_file vps_cnt worker_cnt
	en=$(uci_get "global.enabled" "0")
	cron_en=$(uci_get "global.cron_enabled" "1")
	sched=$(uci_get "global.cron_schedule" "30 5 * * 1")
	vps_en=$(uci_get "vps_output.enabled" "0")
	worker_en=$(uci_get "worker.enabled" "0")
	kv_en=$(uci_get "worker.kv_sync_enabled" "0")
	vps_file=$(uci_get "vps_output.output_file" "/etc/openclash/proxy_provider/cfedge_vps.yaml")
	worker_file=$(uci_get "worker.output_file" "/etc/openclash/proxy_provider/cfedge_worker.yaml")
	vps_cnt=0
	worker_cnt=0
	[ -f "$vps_file" ] && vps_cnt=$(grep -c '^[[:space:]]*-[[:space:]]*name:' "$vps_file" 2>/dev/null || echo 0)
	[ -f "$worker_file" ] && worker_cnt=$(grep -c '^[[:space:]]*-[[:space:]]*name:' "$worker_file" 2>/dev/null || echo 0)

	printf '{"running":%s,"enabled":%s,"cron_enabled":%s,"cron_schedule":"%s","vps_enabled":%s,"vps_nodes":%d,"worker_enabled":%s,"worker_nodes":%d,"kv_sync_enabled":%s}\n' \
		"$([ "$running" = "1" ] && echo true || echo false)" \
		"$([ "$en" = "1" ] && echo true || echo false)" \
		"$([ "$cron_en" = "1" ] && echo true || echo false)" \
		"$(json_escape "$sched")" \
		"$([ "$vps_en" = "1" ] && echo true || echo false)" \
		"$vps_cnt" \
		"$([ "$worker_en" = "1" ] && echo true || echo false)" \
		"$worker_cnt" \
		"$([ "$kv_en" = "1" ] && echo true || echo false)"
}

case "${1:-}" in
	run) cmd_run ;;
	apply) cmd_apply ;;
	reload_oc) cmd_reload_oc ;;
	cron) cmd_cron ;;
	cron_remove) cmd_cron_remove ;;
	status) cmd_status ;;
	*)
		echo "Usage: $0 {run|apply|reload_oc|cron|cron_remove|status}" >&2
		exit 2
		;;
esac
