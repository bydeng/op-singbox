#!/bin/sh
# Lightweight repository self-check. Run from a checkout: sh tests/repo-check.sh
set -eu
cd "$(dirname "$0")/.."

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

[ -f install.sh ] || fail "install.sh missing"
[ -f assets/yacd/group-icons.json ] || fail "group-icons.json missing"
[ -f assets/yacd/policy-icons.css ] || fail "policy-icons.css missing"
[ -f assets/systemd/sing-box.service ] || fail "systemd unit missing"
[ -f assets/systemd/singbox-wait-wan ] || fail "systemd WAN wait helper missing"
[ -f assets/debian/singbox-install-backup.cron ] || fail "Debian cron file missing"
[ -f assets/rules/singbox-install-update-rules ] || fail "rule updater missing"
[ ! -e assets/debian/singbox-install-rules.cron ] || fail "rule-update cron asset must not exist"

# Syntax checks (ash is enough for install.sh).
sh -n install.sh || fail "install.sh syntax"
sh -n assets/systemd/singbox-wait-wan || fail "WAN wait helper syntax"
sh -n assets/rules/singbox-install-update-rules || fail "rule updater syntax"
bash -n assets/backup/backup.sh || fail "backup script syntax"
grep -q '^ExecStart=/usr/local/bin/sing-box run -c /etc/singbox/config.json$' assets/systemd/sing-box.service || fail "systemd ExecStart"
grep -q 'PLATFORM="debian"' install.sh || fail "Debian platform detection"
grep -q 'ensure_dependencies_debian' install.sh || fail "Debian dependency helper"

# Mapping must contain exactly 29 groups, 29 distinct icons, and all files present.
mapcount=$(grep -c '"tag":' assets/yacd/group-icons.json || true)
[ "$mapcount" = 29 ] || fail "expected 29 mapped groups, got $mapcount"
iconcount=$(grep -c '"icon":' assets/yacd/group-icons.json || true)
[ "$iconcount" = 29 ] || fail "expected 29 icon entries, got $iconcount"
for f in $(sed -n 's/.*"icon": "\([^"]*\)".*/\1/p' assets/yacd/group-icons.json); do
	[ -s "assets/yacd/policy-icons/$f" ] || fail "missing mapped icon: $f"
done

# Critical corrected mappings: automatic regions use code badges; Google uses
# the multicolor G icon, never the old wordmark.
grep -A1 '"tag": "日本自动"' assets/yacd/group-icons.json | grep -q '"icon": "JP.png"' || fail "JP mapping"
grep -A1 '"tag": "美国自动"' assets/yacd/group-icons.json | grep -q '"icon": "US.png"' || fail "US mapping"
grep -A1 '"tag": "Google"' assets/yacd/group-icons.json | grep -q '"icon": "Google_Search.png"' || fail "Google mapping"
grep -A1 '"tag": "哔哩哔哩"' assets/yacd/group-icons.json | grep -q '"icon": "bilibili.png"' || fail "Bilibili mapping"
grep -A1 '"tag": "游戏平台"' assets/yacd/group-icons.json | grep -q '"icon": "Steam.png"' || fail "game-platform icon mapping"
if grep -q '"tag": "Steam"' assets/yacd/group-icons.json; then fail "legacy Steam group mapping must be merged into game-platform group"; fi

# Keep both the legacy Yacd CSS-module selector and the current upstream
# Tailwind card-header selector for every mapped group.
legacy_count=$(grep -c '\[class\*="_cardHeader_"\] > span\[class\*="_name_"\]' assets/yacd/policy-icons.css || true)
tailwind_count=$(grep -c '\[class\*="group/card-header"\] > span\[title=' assets/yacd/policy-icons.css || true)
[ "$legacy_count" = 29 ] || fail "expected 29 legacy selectors, got $legacy_count"
[ "$tailwind_count" = 29 ] || fail "expected 29 Tailwind selectors, got $tailwind_count"
grep -q 'YACD_URL_ARCHIVE' install.sh || fail "missing Yacd update source"
grep -q 'yacd-update)' install.sh || fail "missing yacd-update mode"

# Fresh config has empty provider arrays only; it must not contain a hidden
# direct fallback that could win URLTest after a subscription is imported.
[ "$(grep -c '"providers": \[\]' config/config.example.json || true)" = 17 ] || fail "starter config must have empty providers on root + 16 provider groups"
head -n 5 config/config.example.json | grep -q '"providers": \[\]' || fail "providers must be the first top-level field"
if grep -q 'bootstrap-direct' config/config.example.json install.sh assets/luci/main.js; then fail "bootstrap fallback must not be present"; fi
[ -s config/config.example.json ] || fail "starter config missing"
[ -s config/merge-template.jq ] || fail "template merge filter missing"
grep -q 'SINGBOX_INSTALL_API_SECRET' install.sh || fail "missing install-time API secret input"
if grep -q 'API_SECRET.*-ge 8' install.sh; then fail "API secret length restriction must not be enforced"; fi
if grep -q 'read_masked_tty\|stty -echo' install.sh; then fail "API secret and subscription input should remain visible"; fi
grep -q 'WAIT_FOR_SUBSCRIPTION=1' install.sh || fail "missing manual-start state for fresh OpenWrt"
grep -q 'ensure_providers_first' install.sh || fail "providers-first migration missing"

# Unified game-platform selector replaces the Steam-only group. Domestic
# download/CDN rules must be direct; foreign platforms route through the group.
grep -q '"tag": "游戏平台"' config/config.example.json || fail "game-platform selector missing"
grep -q '"outbound": "游戏平台"' config/config.example.json || fail "game-platform route missing"
if grep -q '"outbound": "Steam"' config/config.example.json; then fail "legacy Steam outbound must not remain"; fi
[ "$(grep -c '"outbound": "游戏平台"' config/config.example.json)" = 2 ] || fail "expected two game-platform proxy rules"
for rs in 'geosite-steam' 'geosite-steam@cn' 'geosite-category-games@cn' 'geosite-category-games-cn' 'geosite-category-games-!cn' 'geosite-category-game-platforms-download'; do
	grep -q "\"$rs\"" config/config.example.json || fail "game rule-set missing: $rs"
done
for rs in 'geosite-category-game-platforms-download' 'geosite-category-games@cn' 'geosite-category-games-cn'; do
	grep -A1 "\"rule_set\": \"$rs\"" config/config.example.json | grep -q '"outbound": "直连"' || fail "domestic game rule must be direct: $rs"
done
grep -A1 '"rule_set": "geosite-steam"' config/config.example.json | grep -q '"outbound": "游戏平台"' || fail "Steam non-CN rule must use game-platform group"
# CDN exceptions stay inside the maintained SagerNet category; config must not
# grow an inline domain whitelist or retain the now-redundant @cn subset.
[ "$(grep -c '"steamcontent.com"' config/config.example.json)" = 2 ] || fail "Steam cache suffix supplement must be direct in route and DNS"
if grep -q '"geosite-category-game-platforms-download@cn"' config/config.example.json; then fail "redundant download @cn subset must not remain"; fi
grep -q '"geosite-category-game-platforms-download"' config/config.example.json || fail "official download category must be managed in config and manifest"
# Direct download/domestic rules must precede all Steam/game proxy rules.
line_download=$(grep -nF '"rule_set": "geosite-category-game-platforms-download"' config/config.example.json | head -n 1 | cut -d: -f1)
line_games_cn_direct=$(grep -nF '"rule_set": "geosite-category-games@cn"' config/config.example.json | head -n 1 | cut -d: -f1)
line_games_platforms_cn=$(grep -nF '"rule_set": "geosite-category-games-cn"' config/config.example.json | head -n 1 | cut -d: -f1)
line_steam_proxy=$(grep -nF '"rule_set": "geosite-steam"' config/config.example.json | head -n 1 | cut -d: -f1)
line_steam_cache=$(grep -nF '"steamcontent.com"' config/config.example.json | head -n 1 | cut -d: -f1)
[ "$line_steam_cache" -lt "$line_download" ] && [ "$line_download" -lt "$line_games_cn_direct" ] && [ "$line_games_cn_direct" -lt "$line_games_platforms_cn" ] && [ "$line_games_platforms_cn" -lt "$line_steam_proxy" ] || fail "game direct rules must precede Steam proxy rule"

# Multi-NIC/multi-subnet coverage must stay interface-agnostic.
grep -q '"auto_route": true' config/config.example.json || fail "TUN auto_route missing"
grep -q '"auto_redirect": true' config/config.example.json || fail "TUN auto_redirect missing"
if grep -q -E '"include_interface"|"exclude_interface"' config/config.example.json; then fail "template must not restrict TUN ingress interfaces"; fi
grep -q 'report_multilan_coverage' install.sh || fail "multi-LAN coverage report missing"
grep -q '^net.ipv4.conf.default.forwarding = 1$' assets/sysctl/99-singbox.conf || fail "IPv4 default forwarding missing"
grep -q '^net.ipv6.conf.default.forwarding = 1$' assets/sysctl/99-singbox.conf || fail "IPv6 default forwarding missing"

# Rule-set maintenance is manual-only: keep safe /tmp download + validation,
# but do not install or retain a scheduled rule-update task.
if grep -q '^0 5 \* \* \* ' install.sh assets/debian/*.cron; then fail "scheduled rule-update cron must be removed"; fi
grep -q 'cron.d/singbox-install-rules' install.sh || fail "installer must clean previously scheduled rule cron"
grep -q 'WORK="/tmp/singbox-install-rules.\$\$"' assets/rules/singbox-install-update-rules || fail "rule downloads must use /tmp"
grep -q 'candidate sing-box check failed' assets/rules/singbox-install-update-rules || fail "rule candidate validation missing"
grep -q 'RULES_UPDATER=' install.sh || fail "rule updater install path missing"
grep -q '手动更新规则集' install.sh || fail "interactive menu rule-update option missing"
grep -q 'rules) do_rules_update' install.sh || fail "rules mode dispatch missing"
grep -q '添加代理' install.sh || fail "interactive menu GitHub proxy option missing"
grep -q 'PROXY_DEFAULT_1="https://github.ddyb.cc/"' install.sh || fail "default GitHub proxy 1 missing"
grep -q 'PROXY_DEFAULT_2="https://ghp.ddyb.cc/"' install.sh || fail "default GitHub proxy 2 missing"
grep -q 'manage_proxy' install.sh || fail "proxy menu handler missing"
grep -q 'GITHUB_PROXY_PREFIX' assets/rules/singbox-install-update-rules || fail "rule updater must honor selected GitHub proxy"
grep -q 'github_proxy_download_target' install.sh || fail "codeload-to-github archive proxy rewrite missing"
grep -q 'MODE=sub-add' install.sh || fail "interactive menu add-subscription option missing"
grep -q 'MODE=sub-del' install.sh || fail "interactive menu delete-subscription option missing"
grep -q 'sub-add) do_sub_add' install.sh || fail "add-subscription mode dispatch missing"
grep -q 'sub-del) do_sub_del' install.sh || fail "delete-subscription mode dispatch missing"
grep -q 'probe_subscription_url' install.sh || fail "subscription preflight missing"
grep -q 'reload_singbox_stable' install.sh || fail "post-reload service stability check missing"
grep -q 'recover_failed_subscription_change' install.sh || fail "subscription runtime rollback missing"
grep -q 'MODE=template-update' install.sh || fail "interactive menu template-update option missing"
grep -q 'template-update) do_template_update' install.sh || fail "template-update mode dispatch missing"
grep -q 'merge-template.jq' install.sh || fail "template merge filter not wired into installer"
grep -q 'cleanup_removed_template_rules' install.sh || fail "obsolete template rule cache cleanup missing"

# Bootstrap downloads must be bounded and prefer the mirror to avoid an
# indefinite "downloading from GitHub" state on constrained networks.
grep -q 'timeout "$max_time" uclient-fetch' install.sh || fail "download hard timeout missing"
grep -q 'fetch_with_mirror "$REPO_URL_ARCHIVE" "$tmp/repo.tar.gz" "singbox-install 源码" 60 1' install.sh || fail "bootstrap mirror-first download missing"

# A private config or cache must never be present.
for forbidden in config/config.json config/sub.json config/xbsj.json config/cache.db; do
	[ ! -e "$forbidden" ] || fail "private runtime file must not be in repo: $forbidden"
done

# Minimal secret-looking patterns in text files (strip binary assets first).
if grep -RIlE '(gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]+)' \
	--exclude='*.png' --exclude='*.ico' --exclude='*.ttf' --exclude='*.woff*' --exclude='*.jpg' \
	. >/dev/null 2>&1; then
	fail "possible leaked production token found"
fi

printf 'OK: repo self-check passed (%s mapped groups, %s icons)\n' "$mapcount" "$iconcount"
