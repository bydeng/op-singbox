#!/bin/sh
# singbox-install installer - OpenWrt 25.x / x86_64 and aarch64 / sing-box reF1nd
# BusyBox ash compatible.
set -eu

VERSION_DEFAULT="1.14.6-reF1nd"
REPO_SLUG="${SINGBOX_INSTALL_REPO:-${OP_SINGBOX_REPO:-bydeng/singbox-install}}"
REPO_BRANCH="${SINGBOX_INSTALL_BRANCH:-${OP_SINGBOX_BRANCH:-main}}"
REPO_URL_ARCHIVE="https://codeload.github.com/${REPO_SLUG}/tar.gz/refs/heads/${REPO_BRANCH}"
RELEASE_REPO="reF1nd/sing-box-releases"
YACD_REPO="${OP_YACD_REPO:-MetaCubeX/Yacd}"
YACD_REF="${OP_YACD_REF:-gh-pages}"
YACD_URL_ARCHIVE="https://codeload.github.com/${YACD_REPO}/tar.gz/refs/heads/${YACD_REF}"
PLATFORM=""
DISTRO_NAME=""

SINGBOX_DIR="/etc/singbox"
SB_BIN="/usr/local/bin/sing-box"
SB_INIT="/etc/init.d/sing-box"
LUCI_BASE="/www/luci-static/resources/view/singbox"
LUCI_CTL="/usr/libexec/singbox-ctl"
RULES_UPDATER="/usr/libexec/singbox-install-update-rules"
LUCI_MENU="/usr/share/luci/menu.d/luci-app-singbox.json"
LUCI_ACL="/usr/share/rpcd/acl.d/luci-app-singbox.json"
BACKUP_ROOT="/root/singbox-install-backups"
# Compatibility paths from the earlier repository name. They are only read
# for migration/cleanup and are never used for new installs.
LEGACY_RULES_UPDATER="/usr/libexec/op-singbox-update-rules"
PROXY_STATE_DIR="/etc/singbox-install"
PROXY_SELECTED_FILE="$PROXY_STATE_DIR/github-proxy"
PROXY_CUSTOM_FILE="$PROXY_STATE_DIR/github-proxies.list"
PROXY_DEFAULT_1="https://github.ddyb.cc/"
PROXY_DEFAULT_2="https://ghp.ddyb.cc/"
PROXY_PREFIX=""
if [ "${SINGBOX_INSTALL_GITHUB_PROXY+x}" = x ]; then
	PROXY_PREFIX="$SINGBOX_INSTALL_GITHUB_PROXY"
elif [ -r "$PROXY_SELECTED_FILE" ]; then
	IFS= read -r PROXY_PREFIX < "$PROXY_SELECTED_FILE" || true
fi
if [ -n "$PROXY_PREFIX" ]; then
	case "$PROXY_PREFIX" in
		http://*|https://*)
			case "$PROXY_PREFIX" in
				*/) ;;
				*) PROXY_PREFIX="${PROXY_PREFIX}/" ;;
			esac
			;;
		*) PROXY_PREFIX="" ;;
	esac
fi

MODE="${SINGBOX_INSTALL_MODE:-${OP_SINGBOX_MODE:-}}"
SINGBOX_VERSION="${SINGBOX_VERSION:-$VERSION_DEFAULT}"
CONFIG_PACKAGE="${SINGBOX_INSTALL_CONFIG:-${OP_SINGBOX_CONFIG:-}}"
CONFIG_DEPLOYED=0
WAIT_FOR_SUBSCRIPTION=0
API_SECRET=""
WORK_DIR=""
BACKUP_DIR=""
YACD_STAGE=""
ROLLBACK_ARMED=0
WAS_RUNNING=0
WAS_ENABLED=0
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ASSET_DIR="$SCRIPT_DIR/assets"

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[singbox-install] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[singbox-install] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
	cat <<'EOF'
singbox-install - 通用 OpenWrt 25.x / Debian / Ubuntu sing-box (reF1nd) 一键安装器

用法:
  sh install.sh                 交互式选择模式
  sh install.sh full            全量安装/更新（默认版本 1.14.6-reF1nd）
  sh install.sh yacd            仅注入/恢复 Yacd 策略组图标
  sh install.sh yacd-update     更新 Yacd 到上游 gh-pages 最新构建并恢复图标
  sh install.sh rules           手动下载、校验并更新规则集（不设定时任务）
  sh install.sh proxy           添加/选择 GitHub 加速代理（也用于交互菜单第 5 项）
  sh install.sh sub-add         添加订阅 provider（也用于交互菜单第 6 项）
  sh install.sh sub-del         删除订阅 provider（也用于交互菜单第 7 项）
  sh install.sh template-update 用新模板更新策略组/规则，保留订阅和密钥（菜单第 8 项）

选项:
  --mode full|yacd|yacd-update|rules|proxy|sub-add|sub-del|template-update
                                同一作用（可与 install.sh 后直接跟模式）
  --version <版本>              指定 reF1nd 版本，默认 1.14.6-reF1nd
  --config <目录|tar.gz包>      全量安装时导入私有配置包（含 config.json、
                                sub.json 等；真实凭据不会进入本项目）
  --help                        显示本帮助

环境变量:
  SINGBOX_INSTALL_MODE=full|yacd|yacd-update|rules|proxy|sub-add|sub-del|template-update
                                适合 wget|sh 管道方式（非交互）
  SINGBOX_INSTALL_CONFIG=<路径>      等同 --config
  SINGBOX_INSTALL_API_SECRET=<值>    全新配置的 API secret（任意非空值；也可交互输入）
  SINGBOX_INSTALL_SUBSCRIPTION_URL=<URL>
                                Debian/Ubuntu 全新安装必填订阅地址（也可交互输入）
  SINGBOX_INSTALL_SUB_TAG=<标签>  添加/删除订阅时非交互指定 provider 标签
  SINGBOX_VERSION=<版本>        等同 --version
  SINGBOX_SHA256=<sha256>       非默认版本时提供对应 .tar.gz 的 SHA256
  SINGBOX_INSTALL_REPO=<owner/repo>  仓库位置覆盖（默认 bydeng/singbox-install）
  SINGBOX_INSTALL_GITHUB_PROXY=<前缀> 临时覆盖已选 GitHub 加速代理（空字符串=禁用）
  OP_YACD_REPO=<owner/repo>     Yacd 上游（默认 MetaCubeX/Yacd）
  OP_YACD_REF=<分支/标签>       Yacd 上游构建（默认 gh-pages）
  旧版 OP_SINGBOX_* 环境变量仍作为兼容别名接受。

支持: OpenWrt/ImmortalWrt 25.x、Debian、Ubuntu；uname -m = x86_64 或 aarch64。
      OpenWrt 使用 procd + LuCI；Debian/Ubuntu 使用 systemd + Yacd（无原生 LuCI）。
必须以 root 在目标路由器本地运行。推荐先保存脚本再运行：
  wget -O /tmp/singbox-install.sh https://raw.githubusercontent.com/bydeng/singbox-install/main/install.sh
  sh /tmp/singbox-install.sh
EOF
}

fetch_file() {
	# fetch_file <url> <destination> [max-seconds]
	local url="$1" dest="$2" max_time="${3:-300}"
	rm -f "$dest"
	if command -v uclient-fetch >/dev/null 2>&1; then
		if command -v timeout >/dev/null 2>&1; then
			if ! timeout "$max_time" uclient-fetch -q -T 30 -O "$dest" "$url"; then rm -f "$dest"; return 1; fi
		else
			if ! uclient-fetch -q -T 30 -O "$dest" "$url"; then rm -f "$dest"; return 1; fi
		fi
	elif command -v curl >/dev/null 2>&1; then
		if ! curl -fsSL --connect-timeout 30 --max-time "$max_time" -o "$dest" "$url"; then rm -f "$dest"; return 1; fi
	elif command -v wget >/dev/null 2>&1; then
		if command -v timeout >/dev/null 2>&1; then
			if ! timeout "$max_time" wget -q -T 30 -O "$dest" "$url"; then rm -f "$dest"; return 1; fi
		else
			if ! wget -q -T 30 -O "$dest" "$url"; then rm -f "$dest"; return 1; fi
		fi
	else
		warn "未找到下载工具（uclient-fetch/curl/wget）"
		return 1
	fi
	if [ ! -s "$dest" ]; then rm -f "$dest"; return 1; fi
	return 0
}

fetch_with_mirror() {
	# fetch_with_mirror <url> <destination> [label] [max-seconds] [prefer-mirror:0|1]
	local url="$1" dest="$2" label="${3:-下载内容}" max_time="${4:-300}" prefer_mirror="${5:-0}"
	local mirror_prefix
	if [ "${SINGBOX_INSTALL_MIRROR+x}" = x ]; then
		mirror_prefix="$SINGBOX_INSTALL_MIRROR"
	else
		mirror_prefix="${OP_SINGBOX_MIRROR-https://gh-proxy.com/}"
	fi
	if [ -n "$mirror_prefix" ]; then
		case "$mirror_prefix" in
			*/) ;;
			*) mirror_prefix="${mirror_prefix}/" ;;
		esac
	fi
	local proxy_target=""
	if [ -n "$PROXY_PREFIX" ] && proxy_target=$(github_proxy_download_target "$url"); then
		say "使用已选 GitHub 加速代理：${PROXY_PREFIX}"
		if fetch_file "${PROXY_PREFIX}${proxy_target}" "$dest" "$max_time"; then return 0; fi
		warn "已选加速代理下载失败或超时，回退默认下载方式..."
	fi
	local mirror_tried=0
	if [ "$prefer_mirror" = 1 ] && [ -n "$mirror_prefix" ]; then
		say "尝试通过 GitHub 镜像下载（单次最长 ${max_time}s）..."
		if fetch_file "${mirror_prefix}${url}" "$dest" "$max_time"; then return 0; fi
		mirror_tried=1
		warn "镜像下载失败或超时，回退 GitHub 直连（单次最长 ${max_time}s）..."
	fi
	if fetch_file "$url" "$dest" "$max_time"; then return 0; fi
	if [ "$mirror_tried" = 0 ] && [ -n "$mirror_prefix" ]; then
		warn "GitHub 直连下载失败或超时，尝试镜像：${mirror_prefix}"
		if fetch_file "${mirror_prefix}${url}" "$dest" "$max_time"; then return 0; fi
	fi
	warn "${label}下载失败（直连与镜像均失败）"
	return 1
}

parse_args() {
	while [ $# -gt 0 ]; do
		case "$1" in
			full|yacd|yacd-update|update-yacd|rules|update-rules|proxy|sub-add|sub-del|add-sub|del-sub|template-update|update-template)
				[ -z "$MODE" ] || die "模式重复指定"
				MODE="$1"; shift ;;
			--mode)
				[ $# -ge 2 ] || die "--mode 缺少参数"
				[ -z "$MODE" ] || die "模式重复指定"
				MODE="$2"; shift 2 ;;
			--mode=*)
				[ -z "$MODE" ] || die "模式重复指定"
				MODE="${1#*=}"; shift ;;
			--version)
				[ $# -ge 2 ] || die "--version 缺少参数"
				SINGBOX_VERSION="$2"; shift 2 ;;
			--version=*)
				SINGBOX_VERSION="${1#*=}"; shift ;;
			--config)
				[ $# -ge 2 ] || die "--config 缺少参数"
				CONFIG_PACKAGE="$2"; shift 2 ;;
			--config=*)
				CONFIG_PACKAGE="${1#*=}"; shift ;;
			-h|--help)
				usage; exit 0 ;;
			*)
				warn "未知参数：$1"; usage; exit 2 ;;
		esac
	done
	if [ "$MODE" = "update-yacd" ]; then MODE="yacd-update"; fi
	if [ "$MODE" = "update-rules" ]; then MODE="rules"; fi
	if [ "$MODE" = "add-sub" ]; then MODE="sub-add"; fi
	if [ "$MODE" = "del-sub" ]; then MODE="sub-del"; fi
	if [ "$MODE" = "update-template" ]; then MODE="template-update"; fi
	case "$MODE" in
		""|full|yacd|yacd-update|rules|proxy|sub-add|sub-del|template-update) ;;
		*) die "未知模式：$MODE（仅支持 full、yacd、yacd-update、rules、proxy、sub-add、sub-del、template-update）" ;;
	esac
	SINGBOX_VERSION="${SINGBOX_VERSION#v}"
}

bootstrap_if_needed() {
	[ -f "$ASSET_DIR/init/sing-box.init" ] && return 0
	[ "${SINGBOX_INSTALL_BOOTSTRAPPED:-0}" = "1" ] && die "安装资源缺失：$ASSET_DIR"
	command -v tar >/dev/null 2>&1 || die "缺少 tar"
	local tmp="/tmp/singbox-install-bootstrap.$$"
	rm -rf "$tmp"
	mkdir -p "$tmp" || die "无法创建临时目录"
	say "未检测到本地资源，下载 ${REPO_SLUG}（${REPO_BRANCH}）源码包（约 13 MB）"
	if ! fetch_with_mirror "$REPO_URL_ARCHIVE" "$tmp/repo.tar.gz" "singbox-install 源码" 60 1; then
		rm -rf "$tmp"
		die "下载 singbox-install 资源失败，请检查网络或改用 git clone"
	fi
	say "资源包下载完成，正在解压..."
	if ! tar -xzf "$tmp/repo.tar.gz" -C "$tmp"; then
		rm -rf "$tmp"
		die "解压 singbox-install 资源失败"
	fi
	local top
	top=$(tar -tzf "$tmp/repo.tar.gz" | head -n 1 | cut -d/ -f1)
	[ -n "$top" ] && [ -f "$tmp/$top/install.sh" ] || { rm -rf "$tmp"; die "资源包结构异常"; }
	say "资源准备完成，启动安装/更新流程..."
	if [ $# -gt 0 ]; then
		# Positional options (including a positional mode) are parsed by the
		# child itself. Do not also inject SINGBOX_INSTALL_MODE here, otherwise
		# the child sees the same mode twice and rejects it as duplicate.
		# An environment-supplied mode is already inherited by the child.
		SINGBOX_INSTALL_BOOTSTRAPPED=1 SINGBOX_INSTALL_REPO="$REPO_SLUG" SINGBOX_INSTALL_BRANCH="$REPO_BRANCH" \
			sh "$tmp/$top/install.sh" "$@"
	else
		# Interactive menu choices and SINGBOX_INSTALL_MODE=... have no
		# positional arguments, so pass the resolved mode explicitly.
		SINGBOX_INSTALL_BOOTSTRAPPED=1 SINGBOX_INSTALL_REPO="$REPO_SLUG" SINGBOX_INSTALL_BRANCH="$REPO_BRANCH" SINGBOX_INSTALL_MODE="$MODE" \
			sh "$tmp/$top/install.sh"
	fi
	local rc=$?
	rm -rf "$tmp"
	exit "$rc"
}

cleanup() {
	local rc=$?
	trap - EXIT INT TERM HUP
	if [ "$rc" -ne 0 ] && [ "$ROLLBACK_ARMED" = 1 ] && [ -n "$BACKUP_DIR" ] && [ -f "$BACKUP_DIR/manifest" ]; then
		ROLLBACK_ARMED=0
		warn "安装失败，正在从 $BACKUP_DIR 回滚..."
		rollback_snapshot || warn "自动回滚存在错误，请检查 $BACKUP_DIR"
	fi
	[ -n "$YACD_STAGE" ] && rm -rf "$YACD_STAGE"
	[ -n "$WORK_DIR" ] && rm -rf "$WORK_DIR"
	exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

choose_mode() {
	if [ ! -t 0 ] && [ ! -r /dev/tty ]; then
		die "非交互环境请指定 full、yacd、yacd-update、rules、proxy、sub-add、sub-del 或 template-update，例如：sh install.sh full"
	fi
	printf '\n'
	printf '\033[1;36m══════════════════════════════════════════════════════════════\033[0m\n'
	printf '  \033[1;37msingbox-install\033[0m  ·  sing-box 管理菜单\n'
	printf '\033[1;36m──────────────────────────────────────────────────────────────\033[0m\n'
	printf '  \033[1;36m安装与更新\033[0m\n'
	printf '   \033[1;32m1\033[0m  全量安装 / 更新       sing-box · 配置 · 服务 · 面板\n'
	printf '   \033[1;32m2\033[0m  恢复 Yacd 图标       仅图标，不动配置与进程\n'
	printf '   \033[1;32m3\033[0m  更新 Yacd 面板       上游最新构建 + 自动恢复图标\n'
	printf '  \033[1;36m维护与设置\033[0m\n'
	printf '   \033[1;32m4\033[0m  手动更新规则集       /tmp 校验后原子替换，不设定时\n'
	printf '   \033[1;32m5\033[0m  添加代理             GitHub 下载加速（ddyb / ghp / 自定义）\n'
	printf '  \033[1;36m订阅管理\033[0m\n'
	printf '   \033[1;32m6\033[0m  添加订阅             新增 provider 并加入现有策略组\n'
	printf '   \033[1;32m7\033[0m  删除订阅             移除 provider，至少保留一个\n'
	printf '  \033[1;36m配置管理\033[0m\n'
	printf '   \033[1;32m8\033[0m  更新配置模板        同步新模板的策略组/规则，保留订阅与密钥\n'
	printf '   \033[1;32m0\033[0m  退出\n'
	printf '\033[1;36m──────────────────────────────────────────────────────────────\033[0m\n'
	if [ -n "$PROXY_PREFIX" ]; then
		printf '  GitHub 加速代理：\033[1;32m%s\033[0m\n' "$PROXY_PREFIX"
	else
		printf '  GitHub 加速代理：\033[2m未选择（默认下载）\033[0m\n'
	fi
	printf '\n  请选择 [0-8]: '
	local choice=""
	if [ -r /dev/tty ]; then read -r choice < /dev/tty || true; else read -r choice || true; fi
	case "$choice" in
		1) MODE=full ;;
		2) MODE=yacd ;;
		3) MODE=yacd-update ;;
		4) MODE=rules ;;
		5) MODE=proxy ;;
		6) MODE=sub-add ;;
		7) MODE=sub-del ;;
		8) MODE=template-update ;;
		0|"") exit 0 ;;
		*) die "无效选择：$choice" ;;
	esac
}

save_proxy_selection() {
	mkdir -p "$PROXY_STATE_DIR" || die "无法创建代理配置目录：$PROXY_STATE_DIR"
	chmod 0700 "$PROXY_STATE_DIR" || die "无法设置代理配置目录权限"
	local tmp="${PROXY_SELECTED_FILE}.tmp.$$"
	printf '%s\n' "$1" > "$tmp" || { rm -f "$tmp"; die "保存代理设置失败"; }
	chmod 0600 "$tmp" || { rm -f "$tmp"; die "设置代理设置权限失败"; }
	mv -f "$tmp" "$PROXY_SELECTED_FILE" || { rm -f "$tmp"; die "写入代理设置失败"; }
}

manage_proxy() {
	# Interactive GitHub acceleration proxy picker. The chosen prefix is saved
	# and prepended to every GitHub download URL used by this installer.
	if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
		die "代理设置需要在交互终端运行：sh install.sh proxy"
	fi
	mkdir -p "$PROXY_STATE_DIR" || die "无法创建代理配置目录：$PROXY_STATE_DIR"
	chmod 0700 "$PROXY_STATE_DIR"
	[ -f "$PROXY_CUSTOM_FILE" ] || : > "$PROXY_CUSTOM_FILE"
	chmod 0600 "$PROXY_CUSTOM_FILE"
	local list="/tmp/singbox-install-proxy-list.$$" choice custom selected i p mark=0
	for i in 1 2 3 4 5 6 7 8 9 10; do
		rm -f "$list"
		{
			printf '%s\n%s\n' "$PROXY_DEFAULT_1" "$PROXY_DEFAULT_2"
			while IFS= read -r p || [ -n "$p" ]; do
				[ -n "$p" ] || continue
				printf '%s\n' "$p"
			done < "$PROXY_CUSTOM_FILE"
		} | awk '!seen[$0]++' > "$list" || die "无法生成代理列表"
		chmod 0600 "$list"
		printf '\n\033[1;36m══════════════════════════════════════════════════════════════\033[0m\n' > /dev/tty
		printf '  \033[1;37mGitHub 加速代理\033[0m  ·  添加代理\n' > /dev/tty
		printf '\033[1;36m──────────────────────────────────────────────────────────────\033[0m\n' > /dev/tty
		if [ -n "$PROXY_PREFIX" ]; then
			printf '  当前生效：\033[1;32m%s\033[0m\n\n' "$PROXY_PREFIX" > /dev/tty
		else
			printf '  当前生效：\033[2m未选择（默认下载策略）\033[0m\n\n' > /dev/tty
		fi
		printf '  \033[1;36m可用代理\033[0m\n' > /dev/tty
		i=0
		while IFS= read -r p; do
			i=$((i + 1))
			if [ "$p" = "$PROXY_PREFIX" ]; then
				printf '    \033[1;32m%s) %s  ← 当前\033[0m\n' "$i" "$p" > /dev/tty
			else
				printf '    %s) %s\n' "$i" "$p" > /dev/tty
			fi
		done < "$list"
		printf '\n  \033[1;36m操作\033[0m\n' > /dev/tty
		printf '    \033[1;32ma\033[0m) 添加自定义代理地址\n' > /dev/tty
		printf '    \033[1;32mc\033[0m) 清除 / 不使用加速代理\n' > /dev/tty
		printf '    \033[1;32m0\033[0m) 返回主菜单\n' > /dev/tty
		printf '\n  \033[2m环境变量 SINGBOX_INSTALL_GITHUB_PROXY 可临时覆盖当前选择\033[0m\n' > /dev/tty
		printf '  请选择: ' > /dev/tty
		choice=""
		IFS= read -r choice < /dev/tty || choice=""
		case "$choice" in
			0|"")
				rm -f "$list"
				return 0 ;;
			a|A)
				printf '自定义代理前缀（例如 https://example.com/）: ' > /dev/tty
				custom=""
				IFS= read -r custom < /dev/tty || custom=""
				if [ -n "$custom" ]; then
					case "$custom" in
						http://*|https://*) ;;
						*) warn "代理地址必须以 http:// 或 https:// 开头"; continue ;;
					esac
					if printf '%s' "$custom" | grep -q '[[:space:]]'; then
						warn "代理地址不能包含空白字符"
						continue
					fi
					case "$custom" in
						*/) ;;
						*) custom="${custom}/" ;;
					esac
					if ! grep -Fxq "$custom" "$list"; then
						printf '%s\n' "$custom" >> "$PROXY_CUSTOM_FILE" || die "保存自定义代理失败"
					fi
					unset SINGBOX_INSTALL_GITHUB_PROXY 2>/dev/null || true
					save_proxy_selection "$custom"
					PROXY_PREFIX="$custom"
					rm -f "$list"
					say "已选择 GitHub 加速代理：$PROXY_PREFIX"
					return 0
				fi
				;;
			c|C)
				unset SINGBOX_INSTALL_GITHUB_PROXY 2>/dev/null || true
				rm -f "$PROXY_SELECTED_FILE"
				PROXY_PREFIX=""
				rm -f "$list"
				say "已清除 GitHub 加速代理选择；之后的下载使用默认策略"
				return 0 ;;
			*[!0-9]*)
				warn "无效选择：$choice" ;;
			*)
				if [ "$choice" -ge 1 ] && [ "$choice" -le "$i" ]; then
					selected=$(sed -n "${choice}p" "$list")
					unset SINGBOX_INSTALL_GITHUB_PROXY 2>/dev/null || true
					save_proxy_selection "$selected"
					PROXY_PREFIX="$selected"
					rm -f "$list"
					say "已选择 GitHub 加速代理：$PROXY_PREFIX（之后的下载立即生效）"
					return 0
				fi
				warn "无效选择：$choice" ;;
		esac
	done
	rm -f "$list"
	warn "输入次数过多，未修改代理设置"
	return 0
}

require_root() {
	[ "$(id -u 2>/dev/null || echo 1)" = "0" ] || die "必须用 root 在目标设备本地运行"
}

is_github_download_url() {
	case "$1" in
		https://github.com/*|https://api.github.com/*|https://codeload.github.com/*|\
		https://raw.githubusercontent.com/*|https://objects.githubusercontent.com/*|\
		https://release-assets.githubusercontent.com/*|https://gist.githubusercontent.com/*)
			return 0 ;;
	esac
	return 1
}

github_proxy_download_target() {
	# The two built-in accelerators proxy github.com but not codeload.github.com.
	# Rewrite source archives to GitHub's equivalent archive URL before
	# prepending the selected accelerator. Other GitHub URLs stay unchanged.
	case "$1" in
		https://codeload.github.com/*/tar.gz/*)
			local rest="${1#https://codeload.github.com/}"
			local repo="${rest%%/tar.gz/*}"
			local ref="${rest#*/tar.gz/}"
			if [ -n "$repo" ] && [ -n "$ref" ]; then
				printf 'https://github.com/%s/archive/%s.tar.gz' "$repo" "$ref"
				return 0
			fi ;;
	esac
	if is_github_download_url "$1"; then
		printf '%s' "$1"
		return 0
	fi
	return 1
}

check_platform() {
	if [ -r /etc/openwrt_release ]; then
		# shellcheck disable=SC1091
		. /etc/openwrt_release
		local rel="${DISTRIB_RELEASE:-}"
		case "$rel" in
			25.*) ;;
			*) die "OpenWrt 仅支持 25.x，当前：${DISTRIB_DESCRIPTION:-${rel:-未知}}" ;;
		esac
		PLATFORM="openwrt"
		DISTRO_NAME="${DISTRIB_DESCRIPTION:-OpenWrt $rel}"
	elif [ -r /etc/os-release ]; then
		# shellcheck disable=SC1091
		. /etc/os-release
		case "${ID:-}" in
			debian|ubuntu)
				PLATFORM="debian"
				DISTRO_NAME="${PRETTY_NAME:-${NAME:-$ID}}"
				command -v apt-get >/dev/null 2>&1 || die "检测到 Debian/Ubuntu 但未找到 apt-get"
				;;
			*) die "不支持的 Linux 发行版：${PRETTY_NAME:-${ID:-未知}}（支持 OpenWrt 25.x、Debian、Ubuntu）" ;;
		esac
	else
		die "无法识别系统：需要 OpenWrt 25.x、Debian 或 Ubuntu"
	fi
	local m
	m=$(uname -m 2>/dev/null || echo unknown)
	case "$m" in
		x86_64|amd64) ARCH="amd64" ;;
		aarch64|arm64) ARCH="arm64" ;;
		*) die "不支持的 CPU 架构：$m（仅支持 x86_64 和 aarch64）" ;;
	esac
	say "系统：${DISTRO_NAME}（${PLATFORM}）；架构：$m → reF1nd linux-${ARCH}-musl"
}

check_space() {
	local need_kb="$1" free_kb
	free_kb=$(df -Pk /root 2>/dev/null | awk 'NR==2 {print $4}' || true)
	case "$free_kb" in
		''|*[!0-9]*) warn "无法读取 /root 可用空间"; return 0 ;;
	esac
	if [ "$free_kb" -lt "$need_kb" ]; then
		die "/root 可用空间 ${free_kb}KB 不足，需要至少 ${need_kb}KB"
	fi
	say "/root 可用空间：${free_kb}KB"
}

check_route() {
	if ip route show default 2>/dev/null | grep -q '^default'; then
		return 0
	fi
	warn "当前没有默认路由；下载可能失败（已有本地缓存或离线模式除外）"
}

init_backup() {
	local ts
	ts=$(date +%Y%m%d-%H%M%S)
	BACKUP_DIR="$BACKUP_ROOT/${ts}-$$"
	rm -rf "$BACKUP_DIR"
	mkdir -p "$BACKUP_DIR/files" || die "无法创建备份目录"
	chmod 0700 "$BACKUP_ROOT" "$BACKUP_DIR" "$BACKUP_DIR/files"
	: > "$BACKUP_DIR/manifest"
}

snapshot_path() {
	# snapshot_path <absolute path> <backup basename>
	local src="$1" name="$2"
	if [ -e "$src" ] || [ -L "$src" ]; then
		cp -a "$src" "$BACKUP_DIR/files/$name" || die "备份失败：$src"
		printf 'present|%s|%s\n' "$src" "$name" >> "$BACKUP_DIR/manifest"
	else
		printf 'absent|%s|\n' "$src" >> "$BACKUP_DIR/manifest"
	fi
}

rollback_snapshot() {
	set +e
	local kind src name
	# Full-install snapshots own a state.env and may need to stop the new
	# service before restoring the old binary. Yacd-only snapshots never touch
	# sing-box, so a failed UI update must keep the live service untouched.
	if [ -f "$BACKUP_DIR/state.env" ]; then
		if [ "$PLATFORM" = "openwrt" ] && [ -x "$SB_INIT" ]; then
			"$SB_INIT" stop >/dev/null 2>&1
		elif [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
			systemctl stop sing-box.service >/dev/null 2>&1
		fi
		if command -v pidof >/dev/null 2>&1 && pidof sing-box >/dev/null 2>&1; then
			local pids
			pids=$(pidof sing-box)
			# Only stop processes during rollback of the service we just installed.
			kill $pids >/dev/null 2>&1
			sleep 1
		fi
	fi
	while IFS='|' read -r kind src name; do
		[ -n "$src" ] || continue
		if [ "$kind" = "present" ] && [ -n "$name" ] && [ -e "$BACKUP_DIR/files/$name" ]; then
			rm -rf "$src"
			cp -a "$BACKUP_DIR/files/$name" "$src" || warn "恢复失败：$src"
		elif [ "$kind" = "absent" ]; then
			rm -rf "$src"
		fi
	done < "$BACKUP_DIR/manifest"
	if [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
		systemctl daemon-reload >/dev/null 2>&1
	fi
	if [ -f "$BACKUP_DIR/state.env" ]; then
		# shellcheck disable=SC1091
		. "$BACKUP_DIR/state.env"
		if [ "${WAS_RUNNING:-0}" = 1 ]; then
			if [ "$PLATFORM" = "openwrt" ] && [ -x "$SB_INIT" ]; then
				"$SB_INIT" start >/dev/null 2>&1
			elif [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
				systemctl daemon-reload >/dev/null 2>&1
				systemctl start sing-box.service >/dev/null 2>&1
			fi
		fi
	fi
	return 0
}

ensure_dependencies_openwrt() {
	command -v apk >/dev/null 2>&1 || die "未找到 apk（需要 OpenWrt 25.x 的 apk 包管理器）"
	local missing="" pkg
	for pkg in kmod-tun bash ca-bundle uclient-fetch jq luci-base rpcd uhttpd rpcd-mod-file; do
		if ! apk info -e "$pkg" >/dev/null 2>&1; then
			missing="$missing $pkg"
		fi
	done
	if [ -n "$missing" ]; then
		say "安装缺失依赖：$missing"
		# Intentionally word-split the package list.
		# shellcheck disable=SC2086
		apk add $missing || die "apk 安装依赖失败，请检查 OpenWrt 软件源/网络"
	else
		say "依赖包已齐备"
	fi
	command -v uclient-fetch >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || command -v curl >/dev/null 2>&1 || die "没有可用的下载工具"
}

ensure_dependencies_debian() {
	command -v apt-get >/dev/null 2>&1 || die "未找到 apt-get"
	local missing="" pkg status
	for pkg in bash ca-certificates curl iproute2 nftables kmod procps cron tar gzip coreutils jq; do
		status=$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)
		case "$status" in
			*"install ok installed"*) ;;
			*) missing="$missing $pkg" ;;
		esac
	done
	if [ -n "$missing" ]; then
		say "安装缺失依赖（apt）：$missing"
		DEBIAN_FRONTEND=noninteractive apt-get update -qq || die "apt-get update 失败"
		# Intentionally word-split the package list.
		# shellcheck disable=SC2086
		DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $missing || die "apt-get 安装依赖失败"
	else
		say "依赖包已齐备"
	fi
	if [ ! -c /dev/net/tun ]; then
		if command -v modprobe >/dev/null 2>&1; then
			modprobe tun >/dev/null 2>&1 || warn "modprobe tun 失败，请确认内核提供 TUN"
		fi
	fi
	command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || die "没有可用的下载工具"
	command -v awk >/dev/null 2>&1 || die "未找到 awk（Debian/Ubuntu 通常由 mawk 或 gawk 提供）"
}

ensure_dependencies() {
	case "$PLATFORM" in
		openwrt) ensure_dependencies_openwrt ;;
		debian) ensure_dependencies_debian ;;
		*) die "未知平台：$PLATFORM" ;;
	esac
}

checksum_for_version() {
	case "$SINGBOX_VERSION:$ARCH" in
		1.14.6-reF1nd:arm64) echo "adb2bba70b9aed6050d4bb3c4f3852c65e551c81f225af1a58f88b180b366fda" ;;
		1.14.6-reF1nd:amd64) echo "ce4c39d48ae7780dab57891847e2a07f6a19d369fc35867f48d172c7755f08d8" ;;
		*)
			if [ -n "${SINGBOX_SHA256:-}" ]; then
				echo "$SINGBOX_SHA256"
			else
				warn "非默认版本 $SINGBOX_VERSION 没有内置校验和，请设置 SINGBOX_SHA256=<sha256>"
				echo ""
			fi ;;
	esac
}

download_binary() {
	local archive_name="sing-box-${SINGBOX_VERSION}-linux-${ARCH}-musl.tar.gz"
	local url="https://github.com/${RELEASE_REPO}/releases/download/v${SINGBOX_VERSION}/${archive_name}"
	local archive="$WORK_DIR/$archive_name" expected actual
	expected=$(checksum_for_version)
	[ -n "$expected" ] || die "缺少 ${SINGBOX_VERSION} 的 SHA256，未下载"
	say "下载 sing-box ${SINGBOX_VERSION}（${ARCH} musl）"
	fetch_with_mirror "$url" "$archive" "sing-box " || die "sing-box 下载失败：$url"
	actual=$(sha256sum "$archive" | awk '{print $1}')
	[ "$actual" = "$expected" ] || die "SHA256 校验失败：期望 $expected，实际 $actual"
	say "SHA256 校验通过：$actual"
	local list="$WORK_DIR/archive.list"
	tar -tzf "$archive" > "$list" || die "无法读取二进制归档"
	if grep -Eq '(^/|(^|/)\.\.($|/))' "$list"; then die "归档包含不安全路径"; fi
	mkdir -p "$WORK_DIR/new-binary"
	tar -xzf "$archive" -C "$WORK_DIR/new-binary" || die "解压二进制归档失败"
	local extracted_bin
	extracted_bin=$(find "$WORK_DIR/new-binary" -type f -name sing-box | head -n 1 || true)
	[ -n "$extracted_bin" ] && [ -f "$extracted_bin" ] || die "归档中没有 sing-box 可执行文件"
	if [ "$extracted_bin" != "$WORK_DIR/new-binary/sing-box" ]; then
		cp "$extracted_bin" "$WORK_DIR/new-binary/sing-box" || die "准备 sing-box 可执行文件失败"
	fi
	chmod 0755 "$WORK_DIR/new-binary/sing-box"
	if ! "$WORK_DIR/new-binary/sing-box" version 2>/dev/null | grep -Fq "sing-box version ${SINGBOX_VERSION}"; then
		die "解压后的二进制版本不匹配或无法运行"
	fi
}

install_file() {
	# install_file <source> <destination> <mode>
	local src="$1" dest="$2" mode="$3" tmp
	mkdir -p "$(dirname "$dest")" || die "无法创建目录：$(dirname "$dest")"
	tmp="${dest}.singbox-install.$$"
	cp "$src" "$tmp" || die "写入失败：$dest"
	chmod "$mode" "$tmp" || die "设置权限失败：$dest"
	mv -f "$tmp" "$dest" || die "替换失败：$dest"
}

import_config_package() {
	local src="$1" tmp="$WORK_DIR/import-config"
	mkdir -p "$tmp"
	if [ -d "$src" ]; then
		cp -a "$src/." "$tmp/" || die "复制配置目录失败：$src"
	elif [ -f "$src" ]; then
		local list="$WORK_DIR/config-archive.list"
		tar -tzf "$src" > "$list" || die "无法读取配置包：$src"
		if grep -Eq '(^/|(^|/)\.\.($|/))' "$list"; then die "配置包包含不安全路径"; fi
		tar -xzf "$src" -C "$tmp" || die "解压配置包失败：$src"
	else
		die "配置包不存在：$src"
	fi
	if [ -f "$tmp/singbox/config.json" ] && [ ! -f "$tmp/config.json" ]; then
		tmp="$tmp/singbox"
	fi
	[ -f "$tmp/config.json" ] || die "配置包内未找到 config.json"
	mkdir -p "$SINGBOX_DIR"
	cp -a "$tmp/." "$SINGBOX_DIR/" || die "导入私有配置失败"
	say "已导入私有配置包：$src"
}

create_starter_config() {
	# Create a provider-free starter config using the operator-supplied API
	# secret (the same value for the management API and Clash/Yacd API).
	local dest="$1" secret="$2" tmp="${1}.singbox-install.$$"
	jq --arg secret "$secret" '
		.services = ((.services // []) | map(if .type == "api" then .secret = $secret else . end))
		| .experimental.clash_api.secret = $secret
	' "$SCRIPT_DIR/config/config.example.json" > "$tmp" || { rm -f "$tmp"; die "生成初始 config.json 失败（jq）"; }
	chmod 0600 "$tmp" || { rm -f "$tmp"; die "设置初始配置权限失败"; }
	mv -f "$tmp" "$dest" || { rm -f "$tmp"; die "写入初始 config.json 失败"; }
	say "已生成初始 config.json（providers 为空，API secret 已设置为安装时输入值）"
}

import_subscription_url() {
	# import_subscription_url <config.json> <subscription-url>
	# Never echo the URL. Add provider "sub" to every empty providers array.
	local cfg="$1" url="$2" tmp="${1}.singbox-install-sub.$$"
	case "$url" in
		http://*|https://*) ;;
		*) return 1 ;;
	esac
	if printf '%s' "$url" | grep -q '[[:space:]]'; then return 1; fi
	jq --arg url "$url" '
		.providers = [{
			type: "remote",
			tag: "sub",
			url: $url,
			path: "/etc/singbox/sub.json",
			update_interval: "6h",
			health_check: {
				enabled: true,
				url: "https://www.gstatic.com/generate_204",
				interval: "10m",
				timeout: "3s"
			}
		}]
		| .outbounds |= map(if (.providers | type) == "array" then .providers = ["sub"] else . end)
	' "$cfg" > "$tmp" || { rm -f "$tmp"; die "写入订阅到 config.json 失败（jq）"; }
	chmod 0600 "$tmp" || { rm -f "$tmp"; die "设置配置权限失败"; }
	mv -f "$tmp" "$cfg" || { rm -f "$tmp"; die "替换 config.json 失败"; }
	say "订阅已写入 provider “sub”；URL 不在终端回显或日志中打印"
}

prompt_for_api_secret() {
	API_SECRET="${SINGBOX_INSTALL_API_SECRET:-${OP_SINGBOX_API_SECRET:-}}"
	local attempts=0
	if [ -n "$API_SECRET" ]; then
		return 0
	fi
	if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
		die "全新安装需要 API secret：交互运行会提示输入，非交互请设置 SINGBOX_INSTALL_API_SECRET（任意非空值）"
	fi
	while [ "$attempts" -lt 3 ]; do
		attempts=$((attempts + 1))
		printf '\n[singbox-install] 全新安装：请设置 API secret（9090/9095 API 共用，任意非空字符，输入会显示以便核对）\n' > /dev/tty
		printf 'API secret: ' > /dev/tty
		API_SECRET=""
		IFS= read -r API_SECRET < /dev/tty || API_SECRET=""
		if [ -n "$API_SECRET" ]; then
			return 0
		fi
		API_SECRET=""
		warn "API secret 不能为空，请重试"
	done
	die "未设置非空 API secret，安装已中止"
}

prompt_for_subscription() {
	local cfg="$1" url="" attempts=0
	url="${SINGBOX_INSTALL_SUBSCRIPTION_URL:-${OP_SINGBOX_SUBSCRIPTION_URL:-}}"
	if [ -n "$url" ]; then
		valid_subscription_url "$url" || die "SINGBOX_INSTALL_SUBSCRIPTION_URL 格式无效（http/https，且不含空白）"
		probe_subscription_url "$url" || die "SINGBOX_INSTALL_SUBSCRIPTION_URL 预检失败：下载超时、HTTP 错误或未返回有效节点列表"
		import_subscription_url "$cfg" "$url" || die "写入订阅配置失败"
		return 0
	fi
	if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
		die "Debian/Ubuntu 全新安装需要订阅地址：交互运行会提示输入，非交互请设置 SINGBOX_INSTALL_SUBSCRIPTION_URL，或改用 --config 导入完整配置"
	fi
	while [ "$attempts" -lt 3 ]; do
		attempts=$((attempts + 1))
		printf '\n[singbox-install] Debian/Ubuntu 全新安装：请输入 sing-box 订阅 URL（必填，输入会显示以便核对）\n' > /dev/tty
		printf '订阅 URL: ' > /dev/tty
		url=""
		IFS= read -r url < /dev/tty || url=""
		if [ -z "$url" ]; then
			warn "Debian/Ubuntu 全新安装必须输入订阅 URL，请重试"
			continue
		fi
		if valid_subscription_url "$url" && probe_subscription_url "$url" && import_subscription_url "$cfg" "$url"; then
			return 0
		fi
		warn "订阅 URL 格式无效、下载失败或未返回有效节点列表，请检查后重试"
	done
	die "未输入有效的订阅 URL，安装已中止"
}

ensure_providers_first() {
	# Keep the operator-facing provider list at the very top of config.json.
	# JSON object order has no semantic effect; this only rewrites key order.
	local cfg="$1" first tmp
	[ -f "$cfg" ] || return 0
	jq -e 'type == "object" and has("providers")' "$cfg" >/dev/null 2>&1 || return 0
	first=$(jq -r 'keys_unsorted[0]' "$cfg" 2>/dev/null || true)
	if [ "$first" = "providers" ]; then return 0; fi
	tmp="${cfg}.providers-first.$$"
	jq '{providers: .providers} + del(.providers)' "$cfg" > "$tmp" || { rm -f "$tmp"; die "调整 providers 字段顺序失败"; }
	chmod 0600 "$tmp" || { rm -f "$tmp"; die "设置配置权限失败"; }
	mv -f "$tmp" "$cfg" || { rm -f "$tmp"; die "保存 providers 字段顺序失败"; }
	say "配置字段顺序已调整：providers 置顶（配置内容与行为不变）"
}

valid_subscription_url() {
	case "$1" in
		http://?*|https://?*) ;;
		*) return 1 ;;
	esac
	if printf '%s' "$1" | grep -q '[[:space:]]'; then return 1; fi
	return 0
}

probe_subscription_url() {
	# Fetch the provider document into the root-only work directory and require a real node list.
	# A syntactically valid config is not enough: sing-box aborts startup when a
	# remote provider returns HTTP 500 or an error object instead of nodes.
	local url="$1" out="${WORK_DIR}/subscription-probe.json"
	[ -n "${WORK_DIR:-}" ] || return 1
	fetch_file "$url" "$out" 60 || return 1
	jq -e '
		if type == "array" then length > 0
		else
			((.outbounds? | type) == "array" and (.outbounds | length) > 0)
			or ((.endpoints? | type) == "array" and (.endpoints | length) > 0)
		end
	' "$out" >/dev/null 2>&1
}

provider_tag_available() {
	local cfg="$1" tag="$2"
	printf '%s' "$tag" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$' || return 1
	jq -e --arg tag "$tag" '
		(([.providers[]?.tag] | index($tag)) == null)
		and (([.outbounds[]?.tag] | index($tag)) == null)
	' "$cfg" >/dev/null 2>&1 || return 1
	[ ! -e "$SINGBOX_DIR/$tag.json" ]
}

build_add_subscription_candidate() {
	# build_add_subscription_candidate <config> <tag> <url> <candidate>
	local cfg="$1" tag="$2" url="$3" out="$4"
	jq --arg tag "$tag" --arg url "$url" --arg path "$SINGBOX_DIR/$tag.json" '
		.providers = ((.providers // []) + [{
			type: "remote",
			tag: $tag,
			url: $url,
			path: $path,
			update_interval: "6h",
			health_check: {
				enabled: true,
				url: "https://www.gstatic.com/generate_204",
				interval: "10m",
				timeout: "3s"
			}
		}])
		| .outbounds = ((.outbounds // []) | map(
			if (.providers | type) == "array" and ((.providers | index($tag)) == null)
			then .providers += [$tag] else . end
		))
		| .providers as $p | {providers: $p} + del(.providers)
	' "$cfg" > "$out" || die "生成添加订阅候选配置失败（jq）"
}

build_delete_subscription_candidate() {
	# build_delete_subscription_candidate <config> <tag> <candidate>
	local cfg="$1" tag="$2" out="$3"
	jq --arg tag "$tag" '
		.providers = ((.providers // []) | map(select(.tag != $tag)))
		| .outbounds = ((.outbounds // []) | map(
			if (.providers | type) == "array" then .providers = (.providers - [$tag]) else . end
		))
		| .providers as $p | {providers: $p} + del(.providers)
	' "$cfg" > "$out" || die "生成删除订阅候选配置失败（jq）"
}

apply_subscription_candidate() {
	# Validate with the installed sing-box, then atomically replace config.json.
	local candidate="$1" cfg="$SINGBOX_DIR/config.json" tmp="${SINGBOX_DIR}/config.json.subscription-new.$$"
	[ -f "$candidate" ] || die "候选配置不存在"
	"$SB_BIN" check -c "$candidate" > "$WORK_DIR/subscription-check.log" 2>&1 || {
		cat "$WORK_DIR/subscription-check.log" >&2
		die "候选配置未通过 sing-box check，原配置未替换"
	}
	cp "$candidate" "$tmp" || { rm -f "$tmp"; die "写入候选配置失败"; }
	chmod 0600 "$tmp" || { rm -f "$tmp"; die "设置配置权限失败"; }
	mv -f "$tmp" "$cfg" || { rm -f "$tmp"; die "替换 config.json 失败"; }
	say "配置校验通过并已原子保存"
}

reload_singbox_stable() {
	# Trigger reload and require the process to stay alive for several
	# consecutive samples. Provider fetch failures happen asynchronously after
	# HUP, so a successful reload command alone is not enough.
	local reload_ok=0 pids n=0 stable=0
	if [ "$PLATFORM" = "openwrt" ] && [ -x "$SB_INIT" ]; then
		"$SB_INIT" reload >/dev/null 2>&1 && reload_ok=1
	elif [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
		systemctl reload sing-box.service >/dev/null 2>&1 && reload_ok=1
	fi
	if [ "$reload_ok" = 0 ]; then
		pids=$(pidof sing-box 2>/dev/null || true)
		[ -n "$pids" ] && kill -HUP $pids >/dev/null 2>&1 && reload_ok=1
	fi
	[ "$reload_ok" = 1 ] || return 1
	while [ "$n" -lt 16 ]; do
		sleep 1
		n=$((n + 1))
		if pidof sing-box >/dev/null 2>&1; then
			stable=$((stable + 1))
		else
			stable=0
		fi
		if [ "$stable" -ge 4 ]; then return 0; fi
	done
	return 1
}

recover_failed_subscription_change() {
	# Called while rollback is still armed after sing-box rejected a candidate
	# at runtime. Restore config.json from this operation's backup, then start
	# the previous working configuration again.
	local n=0 stable=0
	ROLLBACK_ARMED=0
	warn "sing-box 热加载后未保持运行，正在恢复原配置..."
	rollback_snapshot >/dev/null 2>&1 || warn "恢复备份时出现错误，请检查 $BACKUP_DIR"
	if [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
		systemctl reset-failed sing-box.service >/dev/null 2>&1 || true
		systemctl restart sing-box.service >/dev/null 2>&1 || true
	elif [ "$PLATFORM" = "openwrt" ] && [ -x "$SB_INIT" ]; then
		"$SB_INIT" restart >/dev/null 2>&1 || true
	fi
	while [ "$n" -lt 15 ]; do
		sleep 1
		n=$((n + 1))
		if pidof sing-box >/dev/null 2>&1; then stable=$((stable + 1)); else stable=0; fi
		[ "$stable" -ge 2 ] && break
	done
	if [ "$stable" -ge 2 ]; then
		say "已恢复原配置，sing-box 正在运行"
	else
		warn "原配置已恢复，但 sing-box 未恢复运行；请检查服务日志"
	fi
}

do_sub_add() {
	[ -z "$CONFIG_PACKAGE" ] || die "sub-add 模式不接受 --config"
	[ -f "$SINGBOX_DIR/config.json" ] || die "未找到 $SINGBOX_DIR/config.json，请先运行 full 安装"
	[ -x "$SB_BIN" ] || die "未找到 sing-box 可执行文件"
	prepare_workdir
	local cfg="$SINGBOX_DIR/config.json" tag="" url="" suggested n attempts=0 was_running=0
	suggested="sub"; n=2
	while ! provider_tag_available "$cfg" "$suggested"; do suggested="sub$n"; n=$((n + 1)); done
	tag="${SINGBOX_INSTALL_SUB_TAG:-}"
	if [ -n "$tag" ]; then
		provider_tag_available "$cfg" "$tag" || die "订阅标签格式无效、已存在，或缓存文件 $tag.json 已存在"
	else
		if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
			die "添加订阅需要交互终端，或设置 SINGBOX_INSTALL_SUB_TAG 和 SINGBOX_INSTALL_SUBSCRIPTION_URL"
		fi
		while [ "$attempts" -lt 3 ]; do
			attempts=$((attempts + 1))
			printf '\n[singbox-install] 添加订阅：标签只允许字母、数字、点、下划线、连字符\n' > /dev/tty
			printf '订阅标签 [%s]: ' "$suggested" > /dev/tty
			tag=""
			IFS= read -r tag < /dev/tty || tag=""
			[ -n "$tag" ] || tag="$suggested"
			if provider_tag_available "$cfg" "$tag"; then break; fi
			warn "标签格式无效、已存在，或缓存文件 $tag.json 已存在，请重试"
			tag=""
		done
		[ -n "$tag" ] || die "未输入有效的订阅标签，操作已取消"
	fi
	url="${SINGBOX_INSTALL_SUBSCRIPTION_URL:-}"
	if [ -n "$url" ]; then
		valid_subscription_url "$url" || die "SINGBOX_INSTALL_SUBSCRIPTION_URL 格式无效（需要 http:// 或 https://，且不含空白）"
	else
		attempts=0
		while [ "$attempts" -lt 3 ]; do
			attempts=$((attempts + 1))
			printf '\n[singbox-install] 请输入订阅 “%s” 的 URL（输入会显示以便核对）\n' "$tag" > /dev/tty
			printf '订阅 URL: ' > /dev/tty
			url=""
			IFS= read -r url < /dev/tty || url=""
			if valid_subscription_url "$url"; then break; fi
			url=""
			warn "订阅 URL 格式无效（需要 http:// 或 https://，且不含空白），请重试"
		done
		[ -n "$url" ] || die "未输入有效的订阅 URL，操作已取消"
	fi
	say "预检订阅地址：下载节点列表到临时目录并验证（终端输入会显示，脚本日志不记录 URL）"
	if ! probe_subscription_url "$url"; then
		rm -f "$WORK_DIR/subscription-probe.json"
		die "订阅预检失败：地址超时、返回 HTTP 错误或没有有效节点列表；未修改配置"
	fi
	rm -f "$WORK_DIR/subscription-probe.json"
	if command -v pidof >/dev/null 2>&1 && pidof sing-box >/dev/null 2>&1; then was_running=1; fi
	init_backup
	snapshot_path "$cfg" "config.json"
	ROLLBACK_ARMED=1
	say "备份原配置到 $BACKUP_DIR"
	build_add_subscription_candidate "$cfg" "$tag" "$url" "$WORK_DIR/subscription-added.json"
	ensure_providers_first "$WORK_DIR/subscription-added.json" >/dev/null 2>&1 || true
	apply_subscription_candidate "$WORK_DIR/subscription-added.json"
	if [ "$was_running" = 1 ]; then
		if ! reload_singbox_stable; then
			rm -f "$SINGBOX_DIR/$tag.json"
			recover_failed_subscription_change
			die "添加订阅失败：热加载后 sing-box 未保持运行，已回滚到原配置"
		fi
		ROLLBACK_ARMED=0
		say "sing-box 已热加载并保持运行"
	else
		ROLLBACK_ARMED=0
		if [ "$PLATFORM" = "debian" ]; then
			say "sing-box 当前未运行，配置已保存；请手动执行：systemctl start sing-box"
		else
			say "sing-box 当前未运行，配置已保存；请手动执行：$SB_INIT start"
		fi
	fi
	say "订阅已添加：$tag（URL 输入时显示，不写入脚本日志）；已加入现有策略组的 providers 列表"
}

do_sub_del() {
	[ -z "$CONFIG_PACKAGE" ] || die "sub-del 模式不接受 --config"
	[ -f "$SINGBOX_DIR/config.json" ] || die "未找到 $SINGBOX_DIR/config.json，请先运行 full 安装"
	[ -x "$SB_BIN" ] || die "未找到 sing-box 可执行文件"
	prepare_workdir
	local cfg="$SINGBOX_DIR/config.json" count tag="" choice list="$WORK_DIR/provider-tags.list" cache_path i p was_running=0
	count=$(jq -r '(.providers // []) | length' "$cfg" 2>/dev/null || echo 0)
	if [ "$count" -le 1 ]; then
		die "当前只有 ${count} 个 provider；至少保留一个，不能删除最后一个订阅"
	fi
	jq -r '.providers[]?.tag' "$cfg" > "$list" || die "读取订阅列表失败"
	tag="${SINGBOX_INSTALL_SUB_TAG:-}"
	if [ -n "$tag" ]; then
		jq -e --arg tag "$tag" '[.providers[]? | select(.tag == $tag)] | length == 1' "$cfg" >/dev/null 2>&1 || die "未找到 tag 为 “$tag” 的订阅"
	else
		if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
			die "删除订阅需要交互终端，或设置 SINGBOX_INSTALL_SUB_TAG"
		fi
		i=0
		printf '\n[singbox-install] 删除订阅：请选择要移除的 provider\n' > /dev/tty
		while IFS= read -r p; do
			i=$((i + 1))
			printf '  %s) %s\n' "$i" "$p" > /dev/tty
		done < "$list"
		printf '  0) 取消\n  请选择 [0-%s]: ' "$i" > /dev/tty
		choice=""
		IFS= read -r choice < /dev/tty || choice=""
		case "$choice" in
			0|"") say "已取消删除订阅"; return 0 ;;
			*[!0-9]*) die "无效选择：$choice" ;;
		esac
		if [ "$choice" -lt 1 ] || [ "$choice" -gt "$i" ]; then die "无效选择：$choice"; fi
		tag=$(sed -n "${choice}p" "$list")
	fi
	cache_path=$(jq -r --arg tag "$tag" '.providers[]? | select(.tag == $tag) | .path // empty' "$cfg" | head -n 1)
	if command -v pidof >/dev/null 2>&1 && pidof sing-box >/dev/null 2>&1; then was_running=1; fi
	init_backup
	snapshot_path "$cfg" "config.json"
	ROLLBACK_ARMED=1
	say "备份原配置到 $BACKUP_DIR"
	build_delete_subscription_candidate "$cfg" "$tag" "$WORK_DIR/subscription-removed.json"
	apply_subscription_candidate "$WORK_DIR/subscription-removed.json"
	if [ "$was_running" = 1 ]; then
		if ! reload_singbox_stable; then
			recover_failed_subscription_change
			die "删除订阅失败：热加载后 sing-box 未保持运行，已回滚到原配置"
		fi
		ROLLBACK_ARMED=0
		say "sing-box 已热加载并保持运行"
	else
		ROLLBACK_ARMED=0
		if [ "$PLATFORM" = "debian" ]; then
			say "sing-box 当前未运行，配置已保存；请手动执行：systemctl start sing-box"
		else
			say "sing-box 当前未运行，配置已保存；请手动执行：$SB_INIT start"
		fi
	fi
	if [ -n "$cache_path" ]; then
		case "$cache_path" in
			"$SINGBOX_DIR"/*.json)
				local rest="${cache_path#"$SINGBOX_DIR"/}"
				case "$rest" in
					*/*|*..*|"") warn "缓存路径异常，已跳过清理：$cache_path" ;;
					*)
						if [ -f "$cache_path" ] && [ ! -L "$cache_path" ]; then
							rm -f "$cache_path" && say "已清理订阅缓存：$cache_path"
						fi ;;
				esac ;;
			*) warn "缓存路径不在 $SINGBOX_DIR 下，已跳过清理" ;;
		esac
	fi
	say "订阅已删除：$tag；已从所有策略组的 providers 引用中移除"
}

cleanup_removed_template_rules() {
	# Remove only rule cache files that were in the previous managed manifest
	# and are neither in the new manifest nor referenced by the new config.
	local candidate="$1" desired="$2" old_manifest="$3"
	[ -f "$old_manifest" ] || return 0
	jq -r --slurpfile new "$desired" '
		.rules[]? | . as $r
		| select(([$new[0].rules[].tag] | index($r.tag)) == null)
		| [.file, .tag] | @tsv
	' "$old_manifest" > "$WORK_DIR/template-obsolete.tsv" || return 0
	local file tag
	while IFS="$(printf '\t')" read -r file tag; do
		[ -n "$file" ] || continue
		case "$file" in */*|*..*|.*) warn "跳过异常缓存名：$file"; continue ;; esac
		grep -Fq "\"$file\"" "$candidate" && continue
		if [ -f "$SINGBOX_DIR/rules/$file" ] && [ ! -L "$SINGBOX_DIR/rules/$file" ]; then
			rm -f "$SINGBOX_DIR/rules/$file" && say "已移除模板不再使用的规则缓存：$file（原 $tag）"
		fi
	done < "$WORK_DIR/template-obsolete.tsv"
}

do_template_update() {
	[ -z "$CONFIG_PACKAGE" ] || die "template-update 模式不接受 --config"
	local cfg="$SINGBOX_DIR/config.json"
	local old_tpl="$SINGBOX_DIR/config.example.json"
	local new_tpl="$SCRIPT_DIR/config/config.example.json"
	local filter="$SCRIPT_DIR/config/merge-template.jq"
	local manifest="$SINGBOX_DIR/rules.sources.json"
	local rules_dir="$SINGBOX_DIR/rules"
	[ -f "$cfg" ] || die "未找到 $cfg，请先运行 full 安装"
	[ -f "$old_tpl" ] || die "未找到已安装的旧模板 $old_tpl，无法识别受管策略组；请勿手工删除该文件"
	[ -f "$new_tpl" ] || die "新配置模板缺失：$new_tpl"
	[ -f "$filter" ] || die "模板合并规则缺失：$filter"
	[ -x "$SB_BIN" ] || die "未找到 sing-box 可执行文件"
	command -v jq >/dev/null 2>&1 || die "未找到 jq"
	jq -e 'type == "object" and (.outbounds | type) == "array" and (.route | type) == "object" and (.dns | type) == "object"' "$old_tpl" "$new_tpl" >/dev/null 2>&1 \
		|| die "旧或新配置模板不是有效 JSON 结构"
	prepare_workdir
	local was_running=0 local_mode=0 need_rules=0
	if command -v pidof >/dev/null 2>&1 && pidof sing-box >/dev/null 2>&1; then was_running=1; fi
	init_backup
	snapshot_path "$cfg" "config.json"
	snapshot_path "$old_tpl" "config.example.json"
	if [ -e "$manifest" ]; then snapshot_path "$manifest" "rules.sources.json"; fi
	ROLLBACK_ARMED=1
	say "备份原配置、模板和规则清单到 $BACKUP_DIR"
	if [ -s "$manifest" ] && jq -e '([.route.rule_set[]? | select(.type == "remote")] | length) == 0' "$cfg" >/dev/null 2>&1; then
		local_mode=1
	fi

	local desired="$WORK_DIR/template-desired.manifest.json"
	jq '
		{
			version: 1,
			rules: [
				.route.rule_set[]? | select(.type == "remote") | . as $r
				| ($r.tag | if type == "array" then .[] else . end) as $tag
				| ($r.format // (if (($r.url // "") | endswith(".srs")) then "binary" else "source" end)) as $fmt
				| {tag: $tag, format: $fmt, url: $r.url, file: ($tag + (if $fmt == "binary" then ".srs" else ".json" end))}
			]
		}
	' "$new_tpl" > "$desired" || die "无法从新模板生成规则清单"
	jq -e '.version == 1 and ((.rules | length) > 0) and ([.rules[].tag] | unique | length) == (.rules | length)' "$desired" >/dev/null 2>&1 \
		|| die "新模板规则清单为空或存在重复 tag"
	local tab
	tab=$(printf '\t')
	jq -r '.rules[] | [.tag, .format, .url, .file] | @tsv' "$desired" > "$WORK_DIR/template-desired.tsv" \
		|| die "无法枚举新模板规则清单"

	if [ "$local_mode" = 1 ]; then
		local tag _fmt _url file
		while IFS="$tab" read -r tag _fmt _url file; do
			case "$tag/$file" in */*/*|*..*) die "新模板规则清单包含不安全路径" ;; esac
			if [ ! -s "$rules_dir/$file" ]; then need_rules=1; fi
		done < "$WORK_DIR/template-desired.tsv"
		if [ -s "$manifest" ]; then
			jq -en --slurpfile current "$manifest" --slurpfile wanted "$desired" \
				'(($current[0].rules // []) | sort_by(.tag)) == (($wanted[0].rules // []) | sort_by(.tag))' >/dev/null 2>&1 \
				|| need_rules=1
		else
			need_rules=1
		fi
	fi

	if [ "$local_mode" = 1 ] && [ "$need_rules" = 1 ]; then
		[ -x "$RULES_UPDATER" ] || die "新模板需要更新本地规则缓存，但未找到 $RULES_UPDATER"
		local union="$WORK_DIR/template-rule-union.manifest.json"
		if [ -s "$manifest" ]; then
			jq --slurpfile wanted "$desired" '
				($wanted[0].rules) as $new
				| {version: 1, rules: ([.rules[]? | . as $o | select(([$new[].tag] | index($o.tag)) == null)] + $new)}
			' "$manifest" > "$union" || die "无法生成模板规则并集清单"
		else
			cp "$desired" "$union" || die "无法准备模板规则清单"
		fi
		jq -e '.version == 1 and ((.rules | length) > 0)' "$union" >/dev/null 2>&1 || die "模板规则并集清单无效"
		say "新模板需要未缓存规则集：先下载并验证规则缓存（旧配置暂不替换）..."
		install_file "$union" "$manifest" 0600
		if ! "$RULES_UPDATER" > "$WORK_DIR/template-rules-update.log" 2>&1; then
			tail -n 8 "$WORK_DIR/template-rules-update.log" >&2 || true
			die "新模板规则下载/校验失败；已恢复旧模板、旧清单和配置"
		fi
		say "新模板所需规则集已下载并校验"
	fi

	local candidate="$WORK_DIR/template.new.json"
	jq --slurpfile old "$old_tpl" --slurpfile new "$new_tpl" --arg rules_dir "$rules_dir" --argjson local_mode "$local_mode" \
		-f "$filter" "$cfg" > "$candidate" || die "合并新模板策略组和规则失败"
	if [ "$(jq -S -c . "$cfg")" = "$(jq -S -c . "$candidate")" ]; then
		install_file "$new_tpl" "$old_tpl" 0600
		if [ "$local_mode" = 1 ]; then install_file "$desired" "$manifest" 0600; fi
		ROLLBACK_ARMED=0
		say "策略组和规则已是最新模板，无需修改配置或重启服务；已同步已安装模板文件"
		if [ "$local_mode" = 1 ] && [ -f "$BACKUP_DIR/files/rules.sources.json" ]; then
			cleanup_removed_template_rules "$candidate" "$desired" "$BACKUP_DIR/files/rules.sources.json"
		fi
		return 0
	fi

	local added removed changed rules_added rules_removed dns_added dns_removed rs_added rs_removed
	added=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$new[0].outbounds[].tag] - [$old[0].outbounds[].tag]) | join("、")')
	removed=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$old[0].outbounds[].tag] - [$new[0].outbounds[].tag]) | join("、")')
	changed=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '
		[$new[0].outbounds[] as $n
		| select(([$old[0].outbounds[].tag] | index($n.tag)) != null)
		| select(([$old[0].outbounds[] | select(.tag == $n.tag) | del(.providers)][0]) != ($n | del(.providers)))
		| $n.tag] | join("、")')
	rules_added=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$new[0].route.rules[]] - [$old[0].route.rules[]]) | length')
	rules_removed=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$old[0].route.rules[]] - [$new[0].route.rules[]]) | length')
	dns_added=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$new[0].dns.rules[]] - [$old[0].dns.rules[]]) | length')
	dns_removed=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '([$old[0].dns.rules[]] - [$new[0].dns.rules[]]) | length')
	rs_added=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '(([$new[0].route.rule_set[].tag] | flatten) - ([$old[0].route.rule_set[].tag] | flatten)) | unique | join("、")')
	rs_removed=$(jq -nr --slurpfile old "$cfg" --slurpfile new "$candidate" '(([$old[0].route.rule_set[].tag] | flatten) - ([$new[0].route.rule_set[].tag] | flatten)) | unique | join("、")')
	say "模板差异：策略组新增[${added:-无}] 修改[${changed:-无}] 移除[${removed:-无}]"
	say "规则差异：路由 +$rules_added/-$rules_removed，DNS +$dns_added/-$dns_removed，规则集标签新增[${rs_added:-无}] 移除[${rs_removed:-无}]"
	say "保留 providers、订阅/节点、API secret 及自定义 outbounds/rules"
	apply_subscription_candidate "$candidate"
	if [ "$local_mode" = 1 ]; then install_file "$desired" "$manifest" 0600; fi
	install_file "$new_tpl" "$old_tpl" 0600
	if [ "$was_running" = 1 ]; then
		if ! reload_singbox_stable; then
			recover_failed_subscription_change
			die "模板更新失败：热加载后 sing-box 未保持运行，已回滚原配置"
		fi
		say "sing-box 已热加载并保持运行"
	else
		if [ "$PLATFORM" = "debian" ]; then
			say "sing-box 当前未运行，配置已保存；请手动执行：systemctl start sing-box"
		else
			say "sing-box 当前未运行，配置已保存；请手动执行：$SB_INIT start"
		fi
	fi
	ROLLBACK_ARMED=0
	if [ "$local_mode" = 1 ] && [ -f "$BACKUP_DIR/files/rules.sources.json" ]; then
		cleanup_removed_template_rules "$candidate" "$desired" "$BACKUP_DIR/files/rules.sources.json"
	fi
	say "配置模板更新完成；备份在 $BACKUP_DIR"
}

prepare_singbox_dir() {
	mkdir -p "$SINGBOX_DIR" || die "无法创建 $SINGBOX_DIR"
	if [ -n "$CONFIG_PACKAGE" ]; then
		import_config_package "$CONFIG_PACKAGE"
		CONFIG_DEPLOYED=1
	elif [ -f "$SINGBOX_DIR/config.json" ]; then
		say "检测到现有配置，复用并保留：$SINGBOX_DIR/config.json"
		CONFIG_DEPLOYED=1
	else
		say "未检测到现有 config.json，生成初始配置"
		prompt_for_api_secret
		create_starter_config "$SINGBOX_DIR/config.json" "$API_SECRET"
		API_SECRET=""
		CONFIG_DEPLOYED=1
		if [ "$PLATFORM" = "debian" ]; then
			prompt_for_subscription "$SINGBOX_DIR/config.json"
		else
			WAIT_FOR_SUBSCRIPTION=1
			say "OpenWrt 首次安装：请稍后进入 LuCI → 服务 → sing-box → 添加订阅；添加后手动启动服务"
		fi
	fi
	ensure_providers_first "$SINGBOX_DIR/config.json"

	# Base static UIs are only installed when absent. Existing (possibly newer
	# upstream-updated) Yacd/dashboard installations are never overwritten.
	if [ ! -d "$SINGBOX_DIR/ui" ]; then
		[ -d "$ASSET_DIR/ui-base" ] || die "缺少 Yacd 基础资源"
		cp -a "$ASSET_DIR/ui-base" "$SINGBOX_DIR/ui" || die "安装 Yacd 基础资源失败"
	fi
	if [ ! -d "$SINGBOX_DIR/dashboard" ]; then
		[ -d "$ASSET_DIR/dashboard-base" ] || die "缺少 dashboard 基础资源"
		cp -a "$ASSET_DIR/dashboard-base" "$SINGBOX_DIR/dashboard" || die "安装 dashboard 基础资源失败"
	fi
	if [ ! -f "$SINGBOX_DIR/schema.json" ] && [ -f "$ASSET_DIR/schema.json" ]; then
		cp "$ASSET_DIR/schema.json" "$SINGBOX_DIR/schema.json" || die "安装 schema.json 失败"
	fi
	cp "$SCRIPT_DIR/config/config.example.json" "$SINGBOX_DIR/config.example.json" || die "安装脱敏配置模板失败"
	chmod 0600 "$SINGBOX_DIR/config.example.json"
	if [ "$CONFIG_DEPLOYED" = 0 ]; then
		[ ! -f "$SINGBOX_DIR/config.json" ] || CONFIG_DEPLOYED=1
	fi
}

prepare_workdir() {
	WORK_DIR="/root/.singbox-install.$$"
	rm -rf "$WORK_DIR"
	mkdir -p "$WORK_DIR" || die "无法创建临时工作目录"
	chmod 0700 "$WORK_DIR"
}

stop_old_service_if_running() {
	if [ "$WAS_RUNNING" = 1 ]; then
		say "停止正在运行的旧 sing-box 服务..."
		if [ "$PLATFORM" = "openwrt" ] && [ -x "$SB_INIT" ]; then
			"$SB_INIT" stop >/dev/null 2>&1 || true
		elif [ "$PLATFORM" = "debian" ] && command -v systemctl >/dev/null 2>&1; then
			systemctl stop sing-box.service >/dev/null 2>&1 || true
		fi
		local n=0
		while pidof sing-box >/dev/null 2>&1 && [ "$n" -lt 15 ]; do
			sleep 1
			n=$((n + 1))
		done
		if pidof sing-box >/dev/null 2>&1; then
			warn "旧 sing-box 在 15 秒内没有退出，将终止其 PID"
			kill $(pidof sing-box) >/dev/null 2>&1 || true
			sleep 1
		fi
	fi
}

strip_old_style() {
	awk '
	BEGIN { open_tag="<style id=\"sing-box-policy-icons\">"; close_tag="</style>"; olen=length(open_tag); clen=length(close_tag); skip=0 }
	{
		if (skip) {
			p=index($0, close_tag)
			if (p == 0) next
			s=substr($0, p + clen); skip=0
			if (length(s) == 0) next
		} else {
			s=$0
		}
		out=""; matched=0
		while (length(s) > 0) {
			p=index(s, open_tag)
			if (p == 0) { out=out s; break }
			matched=1; out=out substr(s, 1, p - 1); s=substr(s, p + olen)
			p=index(s, close_tag)
			if (p == 0) { skip=1; break }
			s=substr(s, p + clen)
		}
		if (matched) {
			if (out ~ /[^ \t\r]/) print out
		} else {
			print out
		}
	}' "$1"
}

insert_style() {
	# insert_style <css-file> <index-file> > result
	awk -v cssfile="$1" '
	FNR==NR { style = style $0 "\n"; next }
	{
		p=index($0, "</head>")
		if (!done && p > 0) {
			prefix=substr($0, 1, p - 1)
			if (prefix ~ /[^ \t\r]/) printf "%s\n", prefix
			printf "%s\n", "<style id=\"sing-box-policy-icons\">"
			printf "%s", style
			printf "%s\n", "</style>"
			print substr($0, p)
			done=1
		} else print
	}' "$1" "$2"
}

inject_yacd() {
	local yacd="$SINGBOX_DIR/ui" css="$ASSET_DIR/yacd/policy-icons.css" icons="$ASSET_DIR/yacd/policy-icons"
	[ -f "$yacd/index.html" ] || die "未找到 $yacd/index.html，无法注入 Yacd 图标"
	[ -f "$css" ] || die "缺少图标样式：$css"
	[ -d "$icons" ] || die "缺少图标目录：$icons"
	# Legacy Yacd builds use CSS-module prefixes (_cardHeader_/_name_).
	# Current MetaCubeX/Yacd gh-pages builds use a Tailwind
	# "group/card-header" element whose first span carries title=<group>.
	local js found_header=0 found_name=0 found_tailwind=0
	for js in "$yacd"/assets/*.js; do
		[ -f "$js" ] || continue
		grep -q '_cardHeader_' "$js" && found_header=1
		grep -q '_name_' "$js" && found_name=1
		grep -q 'group/card-header' "$js" && found_tailwind=1
	done
	if ! { [ "$found_header" = 1 ] && [ "$found_name" = 1 ]; } && [ "$found_tailwind" != 1 ]; then
		die "当前 Yacd 结构与图标选择器不匹配；已中止，未改动 index.html"
	fi

	mkdir -p "$yacd/assets/policy-icons" || die "无法创建图标目录"
	cp -f "$icons"/*.png "$yacd/assets/policy-icons/" || die "复制图标失败"
	local cleaned="$WORK_DIR/index.cleaned" new="$WORK_DIR/index.new" md5 newmd5
	strip_old_style "$yacd/index.html" > "$cleaned" || die "读取/清理旧图标样式失败"
	grep -q '</head>' "$cleaned" || die "Yacd index.html 缺少 </head>，无法注入"
	insert_style "$css" "$cleaned" > "$new" || die "生成图标样式失败"
	[ "$(grep -c 'id="sing-box-policy-icons"' "$new" || true)" = 1 ] || die "图标样式块数量异常"
	md5=$(md5sum "$new" | awk '{print $1}')
	if [ -f "$yacd/sw.js" ]; then
		local swtmp="$WORK_DIR/sw.new"
		cp "$yacd/sw.js" "$swtmp" || die "无法读取 sw.js"
		if grep -q '"url":"index.html"' "$swtmp"; then
			sed 's/"revision":"[0-9a-fA-F]*","url":"index.html"/"revision":"'"$md5"'","url":"index.html"/g' "$swtmp" > "$WORK_DIR/sw.new2" || die "更新 sw.js 失败"
			mv "$WORK_DIR/sw.new2" "$swtmp"
			grep -q '"revision":"'"$md5"'","url":"index.html"' "$swtmp" || die "sw.js precache revision 更新失败"
			cp "$swtmp" "$yacd/.sw.js.op.$$" && chmod 0644 "$yacd/.sw.js.op.$$" && mv -f "$yacd/.sw.js.op.$$" "$yacd/sw.js" || die "写回 sw.js 失败"
		else
			warn "sw.js 中未找到 index.html 的 precache 项，跳过 revision 更新"
		fi
	fi
	cp "$new" "$yacd/.index.html.op.$$" || die "写入临时 index.html 失败"
	chmod 0644 "$yacd/.index.html.op.$$" || die "设置 index.html 权限失败"
	mv -f "$yacd/.index.html.op.$$" "$yacd/index.html" || die "替换 index.html 失败"
	[ "$(md5sum "$yacd/index.html" | awk '{print $1}')" = "$md5" ] || die "index.html 写入校验失败"
	local count=0 icon
	for icon in "$icons"/*.png; do [ -f "$icon" ] && count=$((count + 1)); done
	say "Yacd 图标已注入：${count} 个 PNG / $(grep -c 'background-image:' "$new" || true) 条映射；index md5=$md5"
}

download_yacd_archive() {
	local archive="$WORK_DIR/yacd-upstream.tar.gz"
	local list="$WORK_DIR/yacd-archive.list"
	local extract="$WORK_DIR/yacd-extract" top
	say "下载上游 Yacd（${YACD_REPO}@${YACD_REF}）"
	fetch_with_mirror "$YACD_URL_ARCHIVE" "$archive" "Yacd " || die "Yacd 下载失败：$YACD_URL_ARCHIVE"
	tar -tzf "$archive" > "$list" || die "无法读取 Yacd 更新包"
	if grep -Eq '(^/|(^|/)\.\.($|/))' "$list"; then die "Yacd 更新包包含不安全路径"; fi
	top=$(head -n 1 "$list" | cut -d/ -f1)
	[ -n "$top" ] || die "Yacd 更新包为空"
	mkdir -p "$extract" || die "无法创建 Yacd 解压目录"
	tar -xzf "$archive" -C "$extract" || die "解压 Yacd 更新包失败"
	YACD_NEW_SRC="$extract/$top"
	[ -f "$YACD_NEW_SRC/index.html" ] && [ -d "$YACD_NEW_SRC/assets" ] || die "Yacd 更新包缺少 index.html 或 assets"
}

install_full_files() {
	# binary first (replacement is atomic via mv)
	install_file "$WORK_DIR/new-binary/sing-box" "$SB_BIN" 0755
	if [ "$PLATFORM" = "openwrt" ]; then
		install_file "$ASSET_DIR/init/sing-box.init" "$SB_INIT" 0755
	elif [ "$PLATFORM" = "debian" ]; then
		install_file "$ASSET_DIR/systemd/sing-box.service" "/etc/systemd/system/sing-box.service" 0644
		install_file "$ASSET_DIR/systemd/singbox-wait-wan" "/usr/local/libexec/singbox-wait-wan" 0755
	else
		die "未知平台：$PLATFORM"
	fi
	install_file "$ASSET_DIR/sysctl/99-singbox.conf" "/etc/sysctl.d/99-singbox.conf" 0644
	install_file "$ASSET_DIR/backup/backup.sh" "/root/singbox_backup/backup.sh" 0755
	install_file "$ASSET_DIR/rules/singbox-install-update-rules" "$RULES_UPDATER" 0755
	mkdir -p /root/singbox_backup/daily || die "无法创建备份目录"
	chmod 0700 /root/singbox_backup /root/singbox_backup/daily

	if [ "$PLATFORM" = "openwrt" ]; then
		# LuCI management page + constrained backend helper.
		install_file "$ASSET_DIR/luci/main.js" "$LUCI_BASE/main.js" 0644
		install_file "$ASSET_DIR/luci/singbox-ctl" "$LUCI_CTL" 0755
		install_file "$ASSET_DIR/luci/luci-app-singbox.menu.json" "$LUCI_MENU" 0644
		install_file "$ASSET_DIR/luci/luci-app-singbox.acl.json" "$LUCI_ACL" 0644

		# Add the OpenWrt crontab line only when it is not already present.
		mkdir -p /etc/crontabs
		[ -f /etc/crontabs/root ] || : > /etc/crontabs/root
		if ! grep -Fq '/root/singbox_backup/backup.sh' /etc/crontabs/root; then
			{
				printf '\n# singbox-install: sing-box daily backup (keep 30 days)\n'
				printf '30 3 * * * /root/singbox_backup/backup.sh >> /root/singbox_backup/backup.log 2>&1\n'
			} >> /etc/crontabs/root || die "写入 crontab 失败"
		fi
		chmod 0600 /etc/crontabs/root
	else
		# Debian/Ubuntu: a dedicated cron.d file; no OpenWrt LuCI/rpcd files.
		install_file "$ASSET_DIR/debian/singbox-install-backup.cron" "/etc/cron.d/singbox-install-backup" 0644
		systemctl daemon-reload || die "systemctl daemon-reload 失败"
		systemctl enable --now cron.service >/dev/null 2>&1 || warn "cron.service 启用/启动失败，请检查系统 cron"
	fi

	# Apply forwarding settings when available (current source config sets both).
	if command -v sysctl >/dev/null 2>&1; then
		sysctl -p /etc/sysctl.d/99-singbox.conf >/dev/null 2>&1 || warn "sysctl 设置应用返回非零（当前内核可能已设置）"
	fi

	if [ "$PLATFORM" = "openwrt" ]; then
		if [ -x /etc/init.d/rpcd ]; then /etc/init.d/rpcd restart >/dev/null 2>&1 || warn "rpcd 重启失败"; fi
		rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null || true
		if [ -x /etc/init.d/cron ]; then /etc/init.d/cron restart >/dev/null 2>&1 || warn "cron 重启失败"; fi
	fi
}

remove_legacy_runtime_names() {
	# Only called after the new install has fully succeeded and rollback is no
	# longer armed. Rule updates are manual-only now: remove every previously
	# installed scheduled rule-update entry (new and legacy names). Old backups
	# under /root/op-singbox-backups are intentionally left as recovery history.
	if [ "$PLATFORM" = "openwrt" ] && [ -f /etc/crontabs/root ]; then
		if grep -q -E 'daily rule-set update|/usr/libexec/(op-singbox|singbox-install)-update-rules' /etc/crontabs/root; then
			awk 'index($0,"daily rule-set update")==0 && index($0,"/usr/libexec/op-singbox-update-rules")==0 && index($0,"/usr/libexec/singbox-install-update-rules")==0 { print }' \
				/etc/crontabs/root > /etc/crontabs/root.singbox-install.$$ || die "取消规则定时任务失败"
			chmod 0600 /etc/crontabs/root.singbox-install.$$ || die "设置新 crontab 权限失败"
			mv -f /etc/crontabs/root.singbox-install.$$ /etc/crontabs/root || die "写入新 crontab 失败"
			if [ -x /etc/init.d/cron ]; then /etc/init.d/cron restart >/dev/null 2>&1 || warn "cron 重启失败，规则定时任务可能仍在内存中运行"; fi
		fi
	fi
	if [ "$PLATFORM" = "debian" ]; then
		rm -f /etc/cron.d/singbox-install-rules /etc/cron.d/op-singbox-rules
		rm -f /etc/cron.d/op-singbox-backup
	fi
	rm -f "$LEGACY_RULES_UPDATER"
}

wait_for_singbox() {
	local n=0
	while ! pidof sing-box >/dev/null 2>&1 && [ "$n" -lt 20 ]; do sleep 1; n=$((n + 1)); done
	pidof sing-box >/dev/null 2>&1
}

report_multilan_coverage() {
	# auto_route + auto_redirect with no include_interface/exclude_interface is
	# intentionally interface-agnostic: sing-box inserts the local subnet set
	# itself and redirects forwarded traffic from every ingress interface.
	local conf="$1"
	[ -r "$conf" ] || return 0
	command -v jq >/dev/null 2>&1 || return 0
	if jq -e '[.inbounds[]? | select(.type == "tun" and .auto_route == true and .auto_redirect == true)] | length > 0' "$conf" >/dev/null 2>&1; then
		say "多网卡/多网段：TUN 已启用 auto_route + auto_redirect"
	else
		warn "未检测到同时启用 auto_route + auto_redirect 的 TUN 入站；多网段透明代理可能不完整"
	fi
	if jq -e '[.inbounds[]? | select(.type == "tun") | .include_interface[]?, .exclude_interface[]?] | length > 0' "$conf" >/dev/null 2>&1; then
		warn "配置含 include_interface/exclude_interface；透明代理仅覆盖所列入口网卡，请确认每个网段对应网卡均已列入"
	else
		say "透明代理入口接口：未限制（默认覆盖全部网卡/全部网段，无需填写第二网段或接口名）"
	fi
}

do_full() {
	if [ "$PLATFORM" = "debian" ]; then
		command -v systemctl >/dev/null 2>&1 || die "Debian/Ubuntu 全量安装需要 systemd（systemctl 未找到）"
		[ -d /run/systemd/system ] || die "当前未由 systemd 启动（如容器/WSL）；请在 systemd 环境运行，或仅使用 Yacd 相关模式"
	fi
	ensure_dependencies
	check_space 180000
	check_route
	prepare_workdir
	init_backup
	say "备份现有文件到 $BACKUP_DIR"
	snapshot_path "/etc/singbox" "singbox-etc"
	snapshot_path "$SB_BIN" "sing-box.bin"
	snapshot_path "/etc/sysctl.d/99-singbox.conf" "99-singbox.conf"
	snapshot_path "/root/singbox_backup/backup.sh" "backup.sh"
	snapshot_path "$RULES_UPDATER" "singbox-install-update-rules"
	if [ "$PLATFORM" = "openwrt" ]; then
		snapshot_path "$SB_INIT" "sing-box.init"
		snapshot_path "/etc/crontabs/root" "crontab-root"
		snapshot_path "$LUCI_BASE/main.js" "luci-main.js"
		snapshot_path "$LUCI_CTL" "singbox-ctl"
		snapshot_path "$LUCI_MENU" "luci-menu.json"
		snapshot_path "$LUCI_ACL" "luci-acl.json"
		if [ -x "$SB_INIT" ] && "$SB_INIT" enabled >/dev/null 2>&1; then WAS_ENABLED=1; else WAS_ENABLED=0; fi
	else
		snapshot_path "/etc/systemd/system/sing-box.service" "sing-box.service"
		snapshot_path "/etc/systemd/system/multi-user.target.wants/sing-box.service" "sing-box-wants.service"
		snapshot_path "/usr/local/libexec/singbox-wait-wan" "singbox-wait-wan"
		snapshot_path "/etc/cron.d/singbox-install-backup" "singbox-install-backup.cron"
		if systemctl is-enabled --quiet sing-box.service >/dev/null 2>&1; then WAS_ENABLED=1; else WAS_ENABLED=0; fi
	fi
	if pidof sing-box >/dev/null 2>&1; then WAS_RUNNING=1; else WAS_RUNNING=0; fi
	printf 'WAS_RUNNING=%s\nWAS_ENABLED=%s\n' "$WAS_RUNNING" "$WAS_ENABLED" > "$BACKUP_DIR/state.env"

	download_binary

	# Install configuration/static UI into a staging attempt only after all
	# downloads passed. Existing config/cache is never rewritten.
	ROLLBACK_ARMED=1
	if [ -z "$CONFIG_PACKAGE" ] && [ -f "$SINGBOX_DIR/config.json" ]; then
		"$WORK_DIR/new-binary/sing-box" check -c "$SINGBOX_DIR/config.json" >/dev/null 2>&1 || die "现有配置未通过 sing-box check，已终止，不改动当前服务"
	fi
	stop_old_service_if_running

	prepare_singbox_dir
	install_full_files
	# Full install always (re)applies the icon style; this is idempotent.
	if [ -f "$SINGBOX_DIR/ui/index.html" ]; then
		inject_yacd
	fi
	report_multilan_coverage "$SINGBOX_DIR/config.json"
	if [ -x "$RULES_UPDATER" ]; then
		say "准备规则集缓存：下载到 /tmp → 完整验证 → 原子替换（失败不会影响当前配置/服务）"
		if ! "$RULES_UPDATER"; then
			warn "首次规则缓存更新失败；保留当前 remote/local 规则配置，安装继续；不会自动重试，可稍后手动运行 $RULES_UPDATER"
		fi
	fi

	if [ "$CONFIG_DEPLOYED" = 1 ]; then
		"$SB_BIN" check -c "$SINGBOX_DIR/config.json" > "$WORK_DIR/check.log" 2>&1 || { cat "$WORK_DIR/check.log" >&2; die "sing-box check 失败"; }
	fi
	if [ "$WAIT_FOR_SUBSCRIPTION" = 1 ]; then
		warn "OpenWrt 初始配置已生成，但尚未添加订阅；sing-box 未启用、未启动。"
		warn "请打开 LuCI → 服务 → sing-box → 添加订阅（勾选加入现有 providers 分组），保存后手动点击启动。"
		warn "首次启动前不会拉取订阅；服务启动、保存配置和后续热加载由 LuCI 完成。"
	elif [ "$CONFIG_DEPLOYED" = 1 ]; then
		if [ "$PLATFORM" = "openwrt" ]; then
			"$SB_INIT" enable || die "启用 sing-box 开机自启失败"
			"$SB_INIT" start || die "启动 sing-box 服务失败"
			wait_for_singbox || die "sing-box 启动超时，请检查 logread"
		else
			systemctl daemon-reload || die "systemctl daemon-reload 失败"
			systemctl enable sing-box.service || die "启用 sing-box 开机自启失败"
			systemctl start sing-box.service || die "启动 sing-box 服务失败"
			wait_for_singbox || die "sing-box 启动超时，请检查 journalctl -u sing-box"
		fi
		sleep 1
		if [ "$PLATFORM" = "openwrt" ]; then
			pidof sing-box >/dev/null 2>&1 || die "sing-box 启动后退出，请检查 logread"
		else
			pidof sing-box >/dev/null 2>&1 || die "sing-box 启动后退出，请检查 journalctl -u sing-box"
		fi
		say "sing-box 运行中，PID: $(pidof sing-box)"
	else
		warn "全量组件已安装，但未部署真实 config.json；sing-box 服务未启用/未启动。"
		if [ "$PLATFORM" = "openwrt" ]; then
			warn "请用 --config <私有配置包> 重新运行全量安装，或手动放置 $SINGBOX_DIR/config.json 后执行：$SB_INIT enable && $SB_INIT start"
		else
			warn "请用 --config <私有配置包> 重新运行全量安装，或手动放置 $SINGBOX_DIR/config.json 后执行：systemctl enable --now sing-box.service"
		fi
	fi
	ROLLBACK_ARMED=0
	remove_legacy_runtime_names
	say "全量安装完成。备份：$BACKUP_DIR"
}

do_yacd() {
	[ -z "$CONFIG_PACKAGE" ] || die "yacd 模式不接受 --config"
	prepare_workdir
	init_backup
	snapshot_path "$SINGBOX_DIR/ui/index.html" "index.html"
	snapshot_path "$SINGBOX_DIR/ui/sw.js" "sw.js"
	snapshot_path "$SINGBOX_DIR/ui/assets/policy-icons" "policy-icons"
	ROLLBACK_ARMED=1
	inject_yacd
	ROLLBACK_ARMED=0
	say "Yacd 图标注入完成；未修改 sing-box 二进制、配置或运行状态。备份：$BACKUP_DIR"
	say "请刷新/重新打开 Yacd 页面。以后 Yacd 更新只需重新运行：sh install.sh yacd"
}

do_yacd_update() {
	[ -z "$CONFIG_PACKAGE" ] || die "yacd-update 模式不接受 --config"
	[ -d "$SINGBOX_DIR" ] || die "未找到 $SINGBOX_DIR，请先运行 full 安装"
	prepare_workdir
	init_backup
	say "备份现有 Yacd 到 $BACKUP_DIR"
	snapshot_path "$SINGBOX_DIR/ui" "yacd-before-update"
	ROLLBACK_ARMED=1
	download_yacd_archive

	YACD_STAGE="$SINGBOX_DIR/.ui-yacd-new.$$"
	rm -rf "$YACD_STAGE"
	mkdir -p "$YACD_STAGE" || die "无法创建 Yacd 暂存目录"
	cp -a "$YACD_NEW_SRC/." "$YACD_STAGE/" || die "准备新版 Yacd 失败"
	# metacubexd is supplied separately from Yacd. Keep it when replacing the
	# Yacd-managed root files with a fresh upstream gh-pages snapshot.
	if [ -d "$SINGBOX_DIR/ui/metacubexd" ] && [ ! -e "$YACD_STAGE/metacubexd" ]; then
		cp -a "$SINGBOX_DIR/ui/metacubexd" "$YACD_STAGE/metacubexd" || die "保留 metacubexd 失败"
	fi
	say "替换 Yacd 前端文件并恢复策略组图标..."
	rm -rf "$SINGBOX_DIR/ui" || die "移除旧 Yacd 失败"
	mv "$YACD_STAGE" "$SINGBOX_DIR/ui" || die "切换新版 Yacd 失败"
	inject_yacd
	ROLLBACK_ARMED=0
	say "Yacd 更新完成，图标已自动恢复；sing-box 二进制、配置和运行状态均未改动。备份：$BACKUP_DIR"
	say "请刷新/重新打开 Yacd 页面；旧版缓存顽固时清除该站点 Service Worker 后再刷新。"
}

do_rules_update() {
	[ -z "$CONFIG_PACKAGE" ] || die "rules 模式不接受 --config"
	[ -x "$RULES_UPDATER" ] || die "未找到 $RULES_UPDATER；请先运行 full 安装"
	say "手动更新规则集：下载到 /tmp → 完整校验 → 原子替换（不创建定时任务）"
	if "$RULES_UPDATER"; then
		say "规则集更新完成；sing-box 配置字段、服务手动控制方式均未改变"
	else
		die "规则集更新失败；现有配置、规则文件和服务均保持不变"
	fi
}

# ---------- entry ----------
parse_args "$@"
require_root
check_platform
# Show the interactive menu before bootstrapping when no mode was supplied.
# This lets option 5 persist a GitHub proxy and apply it to the source-package
# download itself within the same invocation.
if [ -z "$MODE" ]; then
	while :; do
		choose_mode
		if [ "$MODE" = "proxy" ]; then
			manage_proxy
			MODE=""
			continue
		fi
		break
	done
fi
if [ "$MODE" = "proxy" ]; then
	manage_proxy
	exit 0
fi
case "$MODE" in
	sub-add|sub-del) ;;
	*) bootstrap_if_needed "$@" ;;
esac
case "$MODE" in
	full) do_full ;;
	yacd) do_yacd ;;
	yacd-update) do_yacd_update ;;
	rules) do_rules_update ;;
	sub-add) do_sub_add ;;
	sub-del) do_sub_del ;;
	template-update) do_template_update ;;
	*) die "无效模式：$MODE" ;;
esac
