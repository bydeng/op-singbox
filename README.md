# singbox-install

面向 **OpenWrt 25.x、Debian、Ubuntu（x86_64 / aarch64）** 的 sing-box **reF1nd** 通用一键安装器。

它把一套已经验证过的自托管 sing-box 方案打包为可重复安装的项目：

- sing-box **reF1nd fork**（必须是 reF1nd，官方版不支持配置里的 `providers`）
- TUN 透明代理 + 混合代理的完整配置结构（providers、策略组、rules、DNS/FakeIP）
- 多网卡 / 多网段透明代理：入口接口不写死、不限制，两个及以上 LAN 网段同时生效
- OpenWrt procd 服务 / Debian、Ubuntu systemd 服务、开机自启、重载、依赖检查
- OpenWrt 自定义 LuCI 管理页 **luci-app-singbox**；Debian/Ubuntu 直接使用 sing-box 内置 API 提供的 Yacd/dashboard
- Yacd 策略组图标注入，可在 Yacd 更新后单独恢复；也可一键更新 Yacd 到上游最新构建并自动恢复图标
- 每日配置备份 crontab、sysctl 转发设置
- 安装前备份、失败自动回滚、幂等重复运行

> 本项目只分发脚本、公开 UI 与图标。**不会把真实订阅 URL、token、API 密钥、节点凭据或 `cache.db` 放进公开仓库。**

## 支持范围

| 项目 | 支持 |
|---|---|
| 系统 | OpenWrt / ImmortalWrt 25.x、Debian、Ubuntu（systemd） |
| 架构 | `uname -m` = `x86_64` 或 `aarch64` |
| sing-box | reF1nd fork；默认固定 `1.14.6-reF1nd` |
| 压缩包 | `amd64-musl` / `arm64-musl` |
| 服务管理 | OpenWrt 使用 procd；Debian/Ubuntu 使用 systemd（`sing-box.service`） |
| 管理界面 | OpenWrt 安装 LuCI；Debian/Ubuntu 使用 Yacd（`/etc/singbox/ui`，由 Clash API 提供） |
| 安装方式 | 在目标设备本地以 root 执行 |

不写死任何路由器 IP、板卡、接口名、WAN/LAN 网段、磁盘布局或主机名。设备依赖在运行时检测。

## 快速开始

把脚本保存到目标设备再运行（脚本需要 `assets/`，单独下载 raw 脚本时会自动下载仓库 tarball）：

```sh
wget -O /tmp/singbox-install.sh \
  https://raw.githubusercontent.com/bydeng/singbox-install/main/install.sh
sh /tmp/singbox-install.sh
```

如果 `raw.githubusercontent.com` 返回 503 或连接超时，可改用镜像下载脚本（脚本内部的源码包和 sing-box 下载也带相同的镜像回退）：

```sh
wget -O /tmp/singbox-install.sh \
  'https://gh-proxy.com/https://raw.githubusercontent.com/bydeng/singbox-install/main/install.sh'
sh /tmp/singbox-install.sh
```

交互菜单：

1. **全量安装 / 更新**：sing-box 二进制、配置结构、依赖、procd/systemd 服务、OpenWrt LuCI（仅 OpenWrt）、Yacd 图标、备份任务、sysctl。
2. **仅修改 / 恢复 Yacd 图标**：只改 Yacd 静态前端，不动二进制、配置、订阅缓存和运行状态。
3. **更新 Yacd**：从 `MetaCubeX/Yacd` 上游 `gh-pages` 拉取最新构建，备份并替换前端，自动重新注入策略组图标，不动 sing-box 配置和进程。
4. **手动更新规则集**：下载到 `/tmp`，完整校验后原子替换本地规则；不创建任何定时任务，不影响订阅/服务设置。
5. **添加代理**：选择 GitHub 加速代理。默认内置 `https://github.ddyb.cc/` 和 `https://ghp.ddyb.cc/`，也可添加自定义前缀；选中后，运行脚本的 GitHub 下载都会先添加该前缀。
6. **添加订阅**：输入 provider 标签和订阅 URL，新增 remote provider 并加入现有策略组。
7. **删除订阅**：选择已有 provider 删除，同时从策略组引用和本地缓存中移除。
8. **更新配置模板**：把新模板中变更的策略组、路由规则、DNS 规则和规则集同步到现有配置；保留订阅、节点凭据、API secret 与自定义节点/规则。

非交互：

```sh
sh install.sh full
sh install.sh yacd
sh install.sh yacd-update
sh install.sh rules
sh install.sh proxy
sh install.sh sub-add
sh install.sh sub-del
sh install.sh template-update
```

`update-yacd` 是 `yacd-update` 的等价别名；`update-rules` 是 `rules` 的等价别名；`add-sub` / `del-sub` 分别是 `sub-add` / `sub-del` 的别名；`update-template` 是 `template-update` 的别名。

如果当前环境里脚本旁边没有 `assets/`，会自动从本仓库下载源码 tarball 后继续执行。
非交互模式可通过环境变量传入（用于 `wget | sh`）：

```sh
SINGBOX_INSTALL_MODE=yacd sh /tmp/singbox-install.sh
```

## 从旧名 op-singbox 升级

项目及 GitHub 仓库已更名为 **singbox-install**，旧仓库 URL 由 GitHub 自动重定向。新版运行时路径同步更名：

- 更新器：`/usr/libexec/singbox-install-update-rules`
- 安装备份：`/root/singbox-install-backups`
- Debian/Ubuntu 配置备份 cron：`/etc/cron.d/singbox-install-backup`

环境变量使用 `SINGBOX_INSTALL_*` 前缀；旧版 `OP_SINGBOX_*` 环境变量仍作为兼容别名接受。

在新版上运行一次 `full` 会自动添加新版配置备份 cron/更新器，并移除旧版更新器脚本、所有规则定时更新 crontab 行以及 Debian 的规则更新 cron.d 文件。旧目录 `/root/op-singbox-backups` 中的历史备份会保留供你手动回退，不会删除或移动到新备份目录。

## GitHub 加速代理（菜单“添加代理”）

交互菜单第 5 项或 `sh install.sh proxy` 会打开代理选择菜单。默认提供：

- `https://github.ddyb.cc/`
- `https://ghp.ddyb.cc/`

也可以选择 `a` 添加自定义代理前缀（必须以 `http://` 或 `https://` 开头，脚本自动补末尾 `/`），或选择 `c` 清除选择。选择结果保存在 `/etc/singbox-install/github-proxy`，自定义列表在 `/etc/singbox-install/github-proxies.list`。

选中后，脚本发起的所有 GitHub 下载都会优先使用“选中前缀 + 原始 GitHub URL”：

- 启动阶段下载 `singbox-install` 源码包（codeload）
- sing-box reF1nd 的 GitHub Release 二进制
- Yacd 上游源码包
- 手动/安装时规则更新中的 GitHub 规则 URL（会从 `gh-proxy.com` 前缀切到选中代理）

两个默认加速地址不代理 `codeload.github.com`，所以选中它们时，脚本会把源码包地址先改写为等价的 `https://github.com/<owner>/<repo>/archive/<ref>.tar.gz`，再添加加速前缀；未选择代理时仍使用原来的 codeload 地址。直接 GitHub Release 和 raw 规则 URL 则直接添加前缀。

选中代理失败或超时时，会回退默认直连/镜像策略；下载后的 SHA256 或规则候选配置校验不会被跳过。设置后从主菜单选择其他模式，本次下载立即使用新代理；即使脚本已经启动，也不用先退出重跑。

临时覆盖可设置 `SINGBOX_INSTALL_GITHUB_PROXY=<前缀>`（设为空字符串可临时禁用）。该环境变量只影响当前进程，不改已保存的选择。

## 订阅管理（添加订阅 / 删除订阅）

脚本菜单第 6、7 项或命令行：

```sh
sh install.sh sub-add
sh install.sh sub-del
```

### 添加订阅

- 提示 provider 标签，默认依次建议 `sub`、`sub2`、`sub3`…；只允许字母、数字、`.`、`_`、`-`，最长 32 字符
- 提示订阅 URL（输入会显示以便核对）；支持 http:// 或 https://，不允许空白，URL 不写入脚本日志
- 写入前先下载订阅到 root 私有临时目录 `/root/.singbox-install.<pid>/` 做预检（权限 0700，退出清理）：必须成功获取并包含非空 `outbounds` 或 `endpoints` 节点列表；HTTP 500、超时或错误对象会在修改配置前被拒绝
- 为新 provider 自动创建 `/etc/singbox/<tag>.json` 缓存路径并配置 6 小时更新、健康检查
- 把新 tag 追加到所有现有 `providers` 策略组的引用列表，不会替换旧 provider
- 变更前把原配置备份到 `/root/singbox-install-backups/`，写入前用 `sing-box check` 验证候选配置，成功后原子替换
- 服务正在运行时才热加载，并连续观察约 4 秒确认进程没有退出；若新订阅导致启动失败，会自动恢复操作前的配置并重启旧配置。未运行时只保存配置并提示手动启动，不自动启动
- 非交互可用 `SINGBOX_INSTALL_SUB_TAG=<tag>`、`SINGBOX_INSTALL_SUBSCRIPTION_URL=<url>`

### 删除订阅

- 列出当前所有 provider 标签供选择，不显示 URL
- 至少保留一个 provider；只剩一个时拒绝删除最后一个
- 删除 provider 定义，并从所有策略组的 `providers` 列表中移除该 tag
- 清理对应的 `/etc/singbox/<tag>.json` 订阅缓存（只允许该目录下的普通 JSON 文件）
- 同样先备份原配置、验证候选配置、原子写回，再按运行状态热加载或等待手动启动
- 非交互可用 `SINGBOX_INSTALL_SUB_TAG=<tag>`

## 更新配置模板（菜单“更新配置模板”）

```sh
sh install.sh template-update
# 等价别名
sh install.sh update-template
```

用于在保留现有订阅和本地配置的前提下，升级已安装的 `/etc/singbox/config.json`，把 GitHub 仓库最新模板中变更的策略组和规则同步进来。脚本需要用当前版本（带 `assets/` 或联网自动 bootstrap）运行；已安装的 `/etc/singbox/config.example.json` 是上一版模板基线，不能手工删除。

**从新模板更新：**

- 策略组（`outbounds` 中模板管理的组）：新增组、修改选项/默认值/规则引用、移除旧组。例：旧 `Steam` 单选组移除、`GLOBAL` 入口替换成 `游戏平台`。
- 路由规则 `route.rules`、`route.final` 等模板管理的路由字段
- DNS 规则 `dns.rules`
- 规则集定义：现有配置是本地缓存模式时继续保持 local 模式，不改回 remote；新模板需要的规则集先补齐下载并校验，不再使用的旧托管缓存清理掉
- 成功后将新模板写入 `/etc/singbox/config.example.json`，作为下一次升级基线

**保留不动：**

- 顶层 `providers` 整个列表：订阅 URL、token、路径、更新间隔等凭据均来自 live 配置
- 已有 provider 承载策略组（手动选择、地区手动/自动、自动选择）的 `providers` 引用；新模板新增的此类组自动继承当前全部 providers
- `services`、`experimental`（含 API secret）、`inbounds`、`certificate`、`ntp`、`log`、DNS 服务器/缓存等未托管字段
- 运行时节点选择和 `cache.db`
- 通过比对“旧已安装模板 → 新模板 → live”识别出的操作员自定义 outbounds、route rules、dns rules、rule_set；自定义项追加在托管项之后

**安全行为：**

- 变更前把 live 配置、旧模板、规则清单快照到 `/root/singbox-install-backups/`
- 本地规则缓存模式新增规则时，先下载完整并校验，再合并配置；失败会恢复旧模板、旧清单和配置
- 候选配置经过 `sing-box check` 后原子替换；运行中的服务会热加载并连续观察稳定性，失败自动回滚原配置
- 无差异时不改配置、不重载服务，只同步已安装的模板文件；可重复执行

非交互也可用 `SINGBOX_INSTALL_MODE=template-update`。

## 游戏平台分流（游戏平台策略组）

原 Steam 单选组已升级为 **游戏平台** 组（仍是 29 个策略组、29 个图标，避免保留重叠的旧入口）。旧 `Steam` 策略组已移除；但 Steam 专用的 `geosite-steam@cn`（国内 CDN/站点，直连）与 `geosite-steam`（其余 Steam 域名，走 `游戏平台`）两条规则、规则缓存及规则清单条目继续保留。`游戏平台` 包含 16 个地区手动/自动及“手动选择/自动选择”选项，并额外提供 **直连**；默认选择 **自动选择**，最终出口仍由所选子策略组决定。

`GLOBAL` 中的旧 `Steam` 入口同步替换为 `游戏平台`。游戏规则位于 `geosite-private` 之后、AI / Microsoft 等其他功能规则之前，因此 Xbox 等与 Microsoft 重叠的游戏域名会先进入游戏分流。

平台/服务分类和下载 CDN 主要来自 SagerNet/sing-geosite 的官方规则集。**配置中不再逐条写各平台 CDN 域名**；下载规则主体直接使用官方 `geosite-category-game-platforms-download` 并放到平台代理规则之前。原先的 45 条内联白名单和已被完整规则集覆盖的 `geosite-category-game-platforms-download@cn` 子集均已删除。

仅保留一个最小补充：当前上游 `geosite-category-game-platforms-download` SRS 快照缺少 Steam 的 `cache10-hkg1`、`cache11-hkg1`、`cache12-hkg1` 等新节点（`geosite-steam` 能匹配它们，所以会走代理）。因此在该规则集之前加一条 `domain_suffix: steamcontent.com → 直连` 并用国内 DNS 解析，覆盖全部现有及后续 `cacheN-*.steamcontent.com` 下载主机。实测 `cache10-hkg1/cache11-hkg1` 确实不在官方下载 SRS 中，而 `cache6-hkg1/cache10-tyo3` 在；这个单后缀是必要的上游缺口兜底，不是逐平台白名单。

| 顺序 | 规则集 | 去向 | 覆盖与原因 |
|---:|---|---|---|
| 补充 | `domain_suffix: steamcontent.com` | 直连 | 上游下载 SRS 漏掉部分 Steam cache10/11/12 节点，用这个后缀通用兜底；必须在 `geosite-steam` 之前 |
| 1 | `geosite-category-game-platforms-download` | 直连 | 官方游戏下载 CDN 分类，跨 Steam/Epic/EA/Ubisoft/Blizzard/GOG/Xbox/Riot/Rockstar/Bethesda/PlayStation 等；作为通用下载 CDN 直连规则，**必须在各平台代理规则之前** |
| 2 | `geosite-category-games@cn` | 直连 | 各海外游戏分类中标记为中国大陆直连的商店/品牌站点等条目；放在 Steam 代理规则之前，重叠域名也先直连 |
| 3 | `geosite-category-games-cn` | 直连 | 国内游戏平台：WeGame、TapTap、4399、哔哩哔哩游戏、米哈游国内站点等；同样先于 Steam/海外平台代理规则 |
| 4 | `geosite-steam@cn` | 直连 | Steam 专用的国内 CDN、Steam 中国等域名的显式优先规则 |
| 5 | `geosite-steam` | 游戏平台 | Steam 商店/社区/登录/服务器等非下载域名；由 `游戏平台` 组决定最终出口 |
| 6 | `geosite-category-games-!cn` | 游戏平台 | 海外游戏平台/服务：Steam、Epic、任天堂、PlayStation/索尼、Xbox/Bethesda、EA/Origin、Ubisoft、Blizzard/Activision、Riot、Rockstar/2K/Take-Two、GOG、itch.io、Humble Bundle、Wargaming、Nexon、Roblox、HoYoverse 国际站等 |

判定原则：**专门的文件下载/补丁域名全部交给官方下载分类直连；商店、登录、账号、联机等平台服务交给 `游戏平台` 代理组**。之前 Steam 下载走代理，是因为内联规则的优先级压过了官方下载分类；现在把官方下载分类放在所有 Steam/游戏平台规则之前，不再需要逐条列 CDN。该规则集同时加入 DNS 直连解析列表，使用国内 DNS 返回真实 IP。

官方下载规则集在本网络的实测摘要（2026-12-25，经 `192.168.1.1`）：

| 平台 | 直连下载 CDN / 关键域 | 实测 |
|---|---|---|
| Steam | 官方下载分类中的 `steampipe*.akamaized.net`、`steam.{eca,naeu,ru}.qtlglb.com`、`edge.steam-dns.top.comcast.net` 等；所有 `steamcontent.com` 主机由单后缀补充覆盖 | `cache6/7/9-hkg1` 由官方规则直连；上游漏项 `cache10-hkg1/cache11-hkg1/cache12-hkg1` 由 `steamcontent.com` 后缀直连 |
| Epic | `download.epicgames.com`、`fastly-download.epicgames.com`、`epicgames-download1.akamaized.net`、`egdownload.fastly-edge.com`、`cloudflare.epicgamescdn.com` 及腾讯云 CDN | 可直连；官方分类中旧的 `download2/3/4` 只有失效 CloudFront CNAME、无 A 记录，不会建立连接，无需单独维护例外 |
| EA / Origin | `origin-a.akamaihd.net`、`prod.cloudflare.cdn.ea.com` | 均可连通（根路径 403/404，CDN 正常响应）；`eaassets-a.akamaihd.net` 不属于官方下载分类，仍随 EA 平台规则走 `游戏平台` |
| Ubisoft | `ubisoftconnect.cdn.ubi.com`、`uplaypc-s-ubisoft*.cdn.ubi.com`、`ubisoftconnect.eo-edgefunctions7.com` | 可连通；旧 Uplay 主机证书名不匹配但 HTTP/HTTPS 可连，游戏客户端使用其下载协议 |
| Blizzard / Battle.net | `us/eu/kr.cdn.blizzard.com`、`level3(.ssl).blizzard.com`、`blzddist1-a.akamaihd.net`、`blzddistkr1-a.akamaihd.net`、`blizzard.gcdn.cloudn.co.kr` 及网易国内 CDN | 均可连；韩国节点证书异常但 TCP/TLS 可达，国内节点仍由 `@cn` 规则直连 |
| GOG | `gog-cdn.akamaized.net`、`gog-cdn-fastly.gog.com`、`gog-cdn-fastly-cp77.gog.com`、`gog.qtlglb.com` | CDN 可连通；官方下载分类还包含 `sections/marketing/recommendations/galaxy-promos` 等辅助端点，也随该官方分类处理 |
| Xbox / Microsoft Games | `assets1/2.xboxlive.com`、`xvcf1/2.xboxlive.com`、`xboxlive.cn`、`dl.delivery.mp.microsoft.com`、`tlu.dl.delivery.mp.microsoft.com` | 全球资产主机的旧证书名与当前不同但 TCP/TLS/HTTP 可达；国内域名由 `@cn` 直连 |
| Riot | `*.dyn.riotcdn.net` / `*.secure.dyn.riotcdn.net`（用后缀 `riotcdn.net` 整体覆盖） | 主要下载主机 HTTP 404（CDN 根路径），连接正常 |
| Rockstar | `gamedownloads-rockstargames-com.akamaized.net` | 可连通 |
| Bethesda | `content.cdp.bethesda.net`、`download.cdp.bethesda.net` | 可连通 |
| PlayStation | `dl.playstation.net` | 在官方下载分类中，但当前公共 DNS 无 A/AAAA，规则无可达目标；其他 PSN 服务域名由 `游戏平台` 代理 |
| 任天堂 | 官方下载分类没有列出独立 CDN 条目 | 国内品牌站点直连；国际商店/下载继续由 `游戏平台` 组处理，不猜测强制直连 |

实测的“403/404/400”来自对 CDN 根路径执行 `HEAD` 的响应，代表服务器已通过直连收到请求；真正的资源路径由客户端携带授权/对象名访问。规则配置采用官方分类一个规则集，不在本项目中维护几百条 Steam/CDN 域名缓存。

## Debian / Ubuntu 支持

Debian、Ubuntu 的 `full` 模式使用同一套 sing-box reF1nd 二进制、相同的 `/etc/singbox` 配置结构和 29 组 Yacd 图标，但初始化方式改为 systemd：

| 项目 | Debian / Ubuntu |
|---|---|
| 服务单元 | `/etc/systemd/system/sing-box.service` |
| 启动前等待 WAN 默认路由 | `/usr/local/libexec/singbox-wait-wan`，最多 30 秒 |
| 重载 | `systemctl reload sing-box` → HUP 主进程 |
| 开机自启 | `systemctl enable sing-box` |
| 配置备份 | `/etc/cron.d/singbox-install-backup`（每天 03:30，root） |
| 规则更新 | 手动执行，不安装 cron/timer |
| 依赖 | 用 `apt-get` 自动补装缺少的 `ca-certificates`、`curl`、`jq`、`iproute2`、`nftables`、`kmod`、`procps`、`cron` 等 |
| 管理界面 | 不安装 LuCI（LuCI/rpcd 为 OpenWrt 专用）；使用 sing-box 内置 API 提供的 Yacd |

要求：root、systemd 正在运行（PID 1）、`uname -m` 为 `x86_64` 或 `aarch64`、`apt-get` 可用。适用于 Debian / Ubuntu 常规服务器、虚拟机和云主机；**不支持没有 systemd 的容器直接执行 full**，这类环境请只使用 Yacd 相关模式或手动启动 sing-box。

```sh
# Debian / Ubuntu
sudo sh install.sh full --config /root/singbox-install-private.tar.gz
sudo systemctl status sing-box
sudo systemctl reload sing-box
sudo journalctl -u sing-box -f
```

全新安装时 Yacd 由现有配置的 Clash API 外部界面提供，通常为 `http://<服务器IP>:9095/ui/`（具体端口以私有配置为准）。Yacd 的图标恢复、Yacd 更新模式在 Debian/Ubuntu 上与 OpenWrt 完全相同。随后可使用 `systemctl enable --now sing-box`、`systemctl disable --now sing-box` 管理。

Debian/Ubuntu 全新安装且未给 `--config` 时，脚本会依次在终端提示输入 **API secret**（任意非空字符，两种 API 共用，输入会显示以便核对）和 **订阅 URL**（必填，输入会显示以便核对，不写入脚本日志）；随后自动写入 provider、校验、启用并启动 sing-box。非交互安装必须设置 `SINGBOX_INSTALL_API_SECRET` 与 `SINGBOX_INSTALL_SUBSCRIPTION_URL`，或直接用 `--config` 导入完整私有配置包。

## 全量安装时配置怎么处理

真实配置是私有数据，不在公开仓库里。全量安装有三种情况：

### 1. 目标设备已有 `/etc/singbox/config.json`

直接复用现有配置目录（包括 `sub.json`、其他订阅缓存、`cache.db`、UI），只升级二进制、服务、备份脚本和图标（OpenWrt 上同时升级 LuCI）。不会清空或重置已有配置和策略组选择。

### 2. 全新设备，用 `--config` 导入私有配置包

```sh
sh install.sh full --config /root/singbox-install-private.tar.gz
```

`--config` 可以是目录，也可以是 `.tar.gz`。包内应保留 `/etc/singbox` 的相对结构，例如：

```sh
tar -czf singbox-install-private.tar.gz -C /etc/singbox .
# 或者： tar -czf singbox-install-private.tar.gz -C /etc singbox
```

导入包会放到 `/etc/singbox/`，至少应含 `config.json`，建议一起带上 `sub.json`、`xbsj.json`、`cache.db` 等。脚本会校验归档路径，拒绝绝对路径或 `..`。

### 3. 全新设备，没有私有配置

脚本会从脱敏模板自动生成一个**待导入订阅的初始 `/etc/singbox/config.json`**：

- 保留 29 个策略组、rules、DNS/FakeIP、分流等完整结构
- 删除真实订阅与 providers 配置：`providers: []`，各组原来的 `providers` 引用保留为空数组，便于 LuCI 继续追加
- **不存在直连回退或隐藏 outbound**；没有订阅时配置只是结构完整，不会自动启动
- 安装时提示输入 API secret（任意非空字符、输入会显示以便核对，不做长度/字符种类限制），同一个值写入 `services[].secret` 和 `experimental.clash_api.secret`
- 非交互安装可用 `SINGBOX_INSTALL_API_SECRET` 提供；全新安装未提供 secret 时会明确报错，不会使用弱默认值或公开占位符
- 模板文件仍放在 `/etc/singbox/config.example.json` 供参考，但不会拿占位符当实际 secret

后续导入订阅：

- **OpenWrt**：`full` 安装完成后**不启用、不启动** sing-box。打开 LuCI → 服务 → sing-box → **添加订阅**，填入 tag（默认 `sub`）和订阅 URL；保持默认勾选“将新订阅加入现有 providers 分组”，点击“添加并应用”。保存成功后，手动点击启动（并按需打开“开机自动启动”）。
- **Debian / Ubuntu**：`full` 在全新安装时提示输入订阅 URL（必填，留空会重试，三次无效则中止并回滚）。输入后自动创建 tag 为 `sub` 的 provider，再执行 `sing-box check`、启用并启动服务。
- Debian/Ubuntu 非交互安装可用 `SINGBOX_INSTALL_SUBSCRIPTION_URL` 提供 URL；使用 `--config` 完整私有配置包时不再提示订阅和 API secret。

初始配置的 29 组策略、所有地区手动/自动组、功能组、哔哩哔哩分流与 FakeIP、GLOBAL 排序全部保留。真实订阅 URL、token、API secret 永远不会进入公开仓库。

`config.json` 的顶层字段顺序以 `providers` 开头，便于打开配置后直接看到/编辑订阅列表。已有配置若 `providers` 不在最前，全量安装会仅调整 JSON 键顺序并原子写回；配置内容、行为、策略组和缓存不变。

## 默认安装的组件

| 路径 | 说明 |
|---|---|
| `/usr/local/bin/sing-box` | reF1nd 静态 musl 二进制 |
| `/etc/singbox/` | 配置、缓存、schema、ui、dashboard |
| `/etc/init.d/sing-box` | **OpenWrt** procd 服务；启动前等待默认路由最多 30s；reload 通过 `procd_send_signal` 发 HUP |
| `/etc/systemd/system/sing-box.service` | **Debian/Ubuntu** systemd 服务；`ExecStartPre` 最多等待 WAN 默认路由 30s |
| `/usr/local/libexec/singbox-wait-wan` | systemd 等待默认路由的辅助脚本 |
| `/etc/sysctl.d/99-singbox.conf` | IPv4/IPv6 forwarding |
| `/etc/crontabs/root` | **OpenWrt** 每天 03:30 的配置备份任务 |
| `/etc/cron.d/singbox-install-backup` | **Debian/Ubuntu** 每天 03:30 的配置备份任务（带 root 用户列） |
| `/root/singbox_backup/backup.sh` | 备份 config、provider 缓存、规则缓存/来源清单、服务脚本，保留 30 天 |
| `/usr/libexec/singbox-install-update-rules` | 规则集安全更新器（跨平台 POSIX sh，仅手动调用） |
| `/etc/singbox/rules/` | 验证并原子替换后的本地规则缓存 |
| `/etc/singbox/rules.sources.json` | 规则来源清单（URL、tag、格式），供每日更新使用 |
| `/www/luci-static/resources/view/singbox/main.js` | **OpenWrt** LuCI 管理页 |
| `/usr/libexec/singbox-ctl` | **OpenWrt** LuCI 的受限后端 helper |
| `/usr/share/luci/menu.d/luci-app-singbox.json` | **OpenWrt** LuCI 菜单“服务 → sing-box” |
| `/usr/share/rpcd/acl.d/luci-app-singbox.json` | **OpenWrt** rpcd ACL |

LuCI 管理页功能：运行状态、启动/停止/重启、开机自启、版本与 GitHub 更新检查、配置编辑（JSON 语法 + `sing-box check` 校验 + 热加载）、服务日志、添加/删除 `providers`。

## 依赖

**OpenWrt 25**：脚本用 `apk` 自动补装缺少的包：

`kmod-tun`、`bash`、`ca-bundle`、`uclient-fetch`、`jq`、`luci-base`、`rpcd`、`uhttpd`、`rpcd-mod-file`。

**Debian / Ubuntu**：脚本用 `apt-get` 自动补装缺少的包：

`bash`、`ca-certificates`、`curl`、`jq`、`iproute2`、`nftables`、`kmod`、`procps`、`cron`、`tar`、`gzip`、`coreutils`（`awk` 由系统自带的 `mawk`/`gawk` 提供）。

sing-box 的 TUN 自动重定向还依赖系统 nftables 能力；OpenWrt 25 的 firewall4 默认环境已具备对应内核模块，Debian/Ubuntu 由 `nftables` 包和发行版内核提供。

## 多网卡 / 多网段透明代理

模板和安装脚本**不写死 LAN 接口名、IP 或 CIDR**，因此没有“第二个网段需要额外加白名单”的步骤。例如一台机器同时有 `192.168.200.150/24` 和 `192.168.3.150/24` 两个网段（可在同一网桥的多个 IP，也可在不同物理网卡）：

- TUN 配置固定为 `auto_route: true` + `auto_redirect: true`
- 不设置 `include_interface` / `exclude_interface`，即默认对所有入口接口生效
- sing-box 启动时自动把本机全部直连网段（含第二个、第三个 LAN）加入 nftables 本地地址集合，不绕过本地网络
- 全量安装写入 IPv4/IPv6 全局转发，并为新建接口设置 `conf.default.forwarding = 1`
- 全量安装会打印多网段覆盖检查结果；若已有自定义配置含接口白名单/排除项，会警告只覆盖所列接口

`route.auto_detect_interface: true` 只用于自动选择出站默认路由接口，**不会限制入口网卡数量**。多 WAN 的复杂策略路由/负载均衡不属于本脚本自动配置范围。

设备侧仍需满足：

- 每个网段的客户端把网关指向该网段内的路由器 IP（需要 DHCP 时自行在对应接口开启 DHCP）
- 每个 LAN 接口允许转发；OpenWrt 可把第二 LAN 放进 `lan` 防火墙区域或添加对应的 forward 规则。sing-box 的 `auto_redirect` 会向 fw4 注入 TUN 放行规则
- Debian/Ubuntu 若启用了 ufw/nftables 自定义转发策略，需要允许这些 LAN 到 TUN/外网的转发
- 在 sing-box 运行期间新增/修改网卡 IP 或网段后，重启一次 sing-box 以重建 nftables 本地网段集合和策略路由：

```sh
# OpenWrt
/etc/init.d/sing-box restart
# Debian / Ubuntu
sudo systemctl restart sing-box
```

验证时可在路由器查看：

```sh
ip -4 addr show
ip -4 route
ip rule
nft list table inet sing-box
```

`nft list table inet sing-box` 的 `inet4_local_address_set` 应同时出现两个 LAN 网段；规则中没有 `iifname "br-lan"` 之类的单接口限制。

## 架构、版本与校验

| 架构 | reF1nd 资产 | SHA256（默认 1.14.6-reF1nd，压缩包） |
|---|---|---|
| aarch64 | `sing-box-1.14.6-reF1nd-linux-arm64-musl.tar.gz` | `adb2bba70b9aed6050d4bb3c4f3852c65e551c81f225af1a58f88b180b366fda` |
| x86_64 | `sing-box-1.14.6-reF1nd-linux-amd64-musl.tar.gz` | `ce4c39d48ae7780dab57891847e2a07f6a19d369fc35867f48d172c7755f08d8` |

默认版本校验和来自 GitHub Release API 的 asset digest。`--version <版本>` / `SINGBOX_VERSION` 可覆盖版本；非默认版本需同时给 `SINGBOX_SHA256=<sha256>`。

脚本启动时如果没有本地 `assets/`，会先下载约 13 MB 的源码包。该步骤**优先尝试 `https://gh-proxy.com/` 镜像**，单次最长等待 60 秒；镜像失败或超时才回退 GitHub 直连，并逐步打印“尝试镜像 / 下载完成 / 正在解压”等状态，不再无限停在“从 GitHub 下载”。sing-box 二进制、Yacd 更新等其他下载仍是直连优先、失败后回退镜像，并对单次尝试设置硬超时。

镜像仅作为传输通道，不能绕过校验：sing-box 压缩包继续校验固定 SHA256，规则集更新必须通过临时路径校验，Yacd/源码包仍来自对应 GitHub 上游。可用 `SINGBOX_INSTALL_MIRROR=<前缀>` 覆盖，设为空字符串则禁用镜像回退（旧名 `OP_SINGBOX_MIRROR` 仍兼容）。

## 更新 Yacd

```sh
sh install.sh yacd-update
# 等价：sh install.sh update-yacd
```

流程：

- 从 `https://codeload.github.com/MetaCubeX/Yacd/tar.gz/refs/heads/gh-pages` 下载上游最新已构建静态前端（直连失败时沿用镜像回退）
- 先完整备份现有 `/etc/singbox/ui` 到 `/root/singbox-install-backups/`
- 用上游构建替换 Yacd 根文件与 `assets/`，保留单独的 `/etc/singbox/ui/metacubexd/`
- 自动重新注入 29 个策略组图标，并重算 `sw.js` 的 `index.html` revision
- **不修改** sing-box 二进制、`config.json`、`sub.json` 等缓存，不停止或重启 sing-box
- 任一步失败（下载、解压、结构检查、图标注入）自动回滚整个 `ui` 目录

可用环境变量覆盖上游：`OP_YACD_REPO=<owner/repo>`、`OP_YACD_REF=<分支或标签>`。更新后请刷新 Yacd；若仍看到旧界面，清除该站点的 Service Worker/站点缓存后再刷新。

## Yacd 图标注入

```sh
sh install.sh yacd
```

行为：

- 备份现有 `ui/index.html`、`ui/sw.js`、`ui/assets/policy-icons/` 到 `/root/singbox-install-backups/`
- 只复制本地 PNG 到 `/etc/singbox/ui/assets/policy-icons/`
- 在 `index.html` 的 `</head>` 前写入唯一一个 `<style id="sing-box-policy-icons">…</style>`，先移除旧同名块
- 不依赖旧 Yacd 的 JS/CSS 文件名，也不覆盖它们
- 注入后重新计算 `index.html` MD5，并更新 `sw.js` 里 `{"revision":"<md5>","url":"index.html"}` 的 revision
- 同时兼容两种 Yacd DOM：
  - 旧版 CSS Modules：`#app [class*="_cardHeader_"] > span[class*="_name_"][title="<策略组名>"]`
  - 当前上游 Tailwind 构建：`#app [class*="group/card-header"] > span[title="<策略组名>"]`
- 检查 bundle 中对应的类名标记；两种结构都无法识别时中止并回滚，避免刷坏面板
- 幂等，可反复执行

直接运行 `sh install.sh yacd-update` 可升级并自动恢复图标；如果只是手动替换了 Yacd 导致图标消失，再跑一次 `sh install.sh yacd` 即可恢复。

策略组→图标严格映射见 [`assets/yacd/group-icons.json`](assets/yacd/group-icons.json)。29 个组、29 个图标：

- 手动地区组：真实国旗 `Japan.png`、`Hong_Kong.png`、`Taiwan.png`、`Singapore.png`、`Korea.png`、`Germany.png`、`United_States.png`
- 自动地区组（URLTest）：代码徽章 `JP.png`、`HK.png`、`TW.png`、`SG.png`、`KR.png`、`DE.png`、`US.png`
- Google：`Google_Search.png`（多色 G）
- 哔哩哔哩：`bilibili.png`
- 游戏平台：沿用本地 `Steam.png` 游戏图标
- 其他：见映射 JSON

图标来自 [Qure Color（Koolson/Qure）](https://github.com/Koolson/Qure)，来源索引页为 <https://clashios.app/blog/icon-set>。Qure 的归属与非商业声明见 [`assets/yacd/QURE_README.md`](assets/yacd/QURE_README.md)。本仓库只引用/打包这些图标用于自托管面板，不主张图标版权。

## 规则集更新（手动，无定时任务）

**不创建任何规则定时更新任务**：OpenWrt crontab 不添加 `0 5 * * *`，Debian/Ubuntu 不安装 `/etc/cron.d/singbox-install-rules`。全量安装只安装安全更新器 `/usr/libexec/singbox-install-update-rules`，并在安装流程中尝试准备一次初始本地缓存；以后只在手动执行时更新：

可在交互菜单选择 **4) 手动更新规则集**，或执行：

```sh
sh install.sh rules
# 等价：sh install.sh update-rules
# 也可以直接调用：
/usr/libexec/singbox-install-update-rules
```

如果从旧版本升级，全量安装成功后会清理之前安装的规则更新器 cron 行、Debian 的 `/etc/cron.d/singbox-install-rules` 与旧名 `/etc/cron.d/op-singbox-rules`，并移除旧版更新器脚本 `/usr/libexec/op-singbox-update-rules`。

更新流程：

1. 第一次运行时，从 `/etc/singbox/config.json` 的 `route.rule_set` 读取所有 `type: remote` 规则，包括 tag 数组和 `{tag}` URL 模板
2. 下载全部规则到全新的 `/tmp/singbox-install-rules.<pid>/downloads/`，不写现有规则文件
3. 用 `/tmp` 中的新规则生成临时配置，执行完整 `sing-box check`；任何下载/格式/校验失败都会退出并保留原配置、原规则和运行状态
4. 全部通过后，才复制到同文件系统的暂存目录，再对每个规则文件做原子 `mv` 替换
5. 首次成功后把 `route.rule_set` 从 remote 迁移为 local，路径为 `/etc/singbox/rules/{tag}.srs` 或 `.json`，来源 URL 保存到 `/etc/singbox/rules.sources.json`
6. 之后每次手动运行时用来源清单下载、验证并原子替换本地规则文件；若 sing-box 正在运行，发送 HUP reload

设计上：

- **不会边下载边覆盖**；下载到 `/tmp` 并通过全量校验之前，live 规则文件保持不变
- 全部文件验证通过后才逐个同文件系统原子替换，旧文件始终是完整可用的版本
- 不打印规则 URL；只输出正在处理的规则 tag 与结果
- 首次缓存准备失败不会导致安装失败：保留原来的 remote 配置，之后不会自动重试，可随时手动运行
- 手动运行示例：

```sh
/usr/libexec/singbox-install-update-rules
```

每日配置备份同时包含 `config.json`、`rules/` 缓存与 `rules.sources.json`。

## 备份、回滚与失败处理

每次安装（全量、仅 Yacd 图标或 Yacd 更新）都会在 `/root/singbox-install-backups/` 创建带时间戳目录（权限 0700），其中 `manifest` 记录原始目标是否存在及备份文件名。

- 全量安装先下载、校验 SHA256、检查二进制版本；已有配置还会先用新二进制 `sing-box check`
- 关键写操作开始后如果失败，EXIT trap 会恢复被替换的文件/目录并重启原来运行的服务
- 依赖包安装不回滚（系统包管理器的正常副作用）
- 日志/输出不打印 provider URL、token、密码或 API secret

## 卸载

本项目没有破坏性的一键卸载开关。需要卸载时先停止服务并禁止自启：

```sh
/etc/init.d/sing-box stop
/etc/init.d/sing-box disable
```

然后按需删除/恢复安装的文件。若需要恢复到安装前，可从最近一次成功安装的备份目录手动恢复（先停止服务，再备份当前内容）：

```sh
B=/root/singbox-install-backups/<时间戳-PID>
```

`manifest` 每行是 `状态|原路径|备份文件名`：`present` 时原文件/目录在 `files/<备份文件名>`，`absent` 表示安装前本来不存在。仅图标模式备份只包含 `index.html`、`sw.js`、`policy-icons/`，不要用它恢复整个 `/etc/singbox`。Yacd 更新模式备份的是完整 `ui` 目录；失败时脚本自动恢复它。

如需彻底清理且无需回退：

- **OpenWrt**：停止并禁用 `/etc/init.d/sing-box`，删除 `/etc/singbox`、procd 脚本、二进制、LuCI 四个文件、`/usr/libexec/singbox-install-update-rules`、备份脚本与 crontab 对应行、sysctl 文件；重启 rpcd/cron。
- **Debian/Ubuntu**：`systemctl disable --now sing-box`，删除 `/etc/singbox`、`/etc/systemd/system/sing-box.service`、`/etc/systemd/system/multi-user.target.wants/sing-box.service`、`/usr/local/libexec/singbox-wait-wan`、`/usr/libexec/singbox-install-update-rules`、二进制、`/etc/cron.d/singbox-install-backup`、备份脚本、sysctl 文件，然后执行 `systemctl daemon-reload`。没有安装 LuCI/rpcd 文件。

删除真实配置前请确认你有私有备份。

## 安全注意事项

- 不要把 `/etc/singbox/config.json`、`sub.json`、`xbsj.json`、`cache.db`、真实订阅 URL、API secret、路由器密码提交到公开 Git 仓库
- 不要把完整 `/root/singbox-install-backups` 上传到公开位置
- 默认 LuCI/Clash API 监听端口沿用当前配置，建议只在可信局域网使用，按需修改 secret；Debian/Ubuntu 对外网暴露 9090/9095 前请自行配置防火墙
- 执行前建议确认目标系统的软件源可用、`/root` 有足够剩余空间（全量约需 180MB 以上临时/备份空间）

## 已验证与未验证

- 已实际下载 reF1nd `1.14.6-reF1nd` 的 arm64/amd64 release 资产，压缩包 SHA256 与 GitHub digest 一致；arm64 二进制已运行验证，amd64 解压后的 ELF 头为 x86-64
- 已在 OpenWrt 25.12.2 aarch64 实机验证现有部署的 LuCI、Yacd 图标注入模式及全量脚本幂等安装
- 已在 OpenWrt 25.12.2 aarch64 实测 `yacd-update`：更新到 `MetaCubeX/Yacd` 上游 gh-pages 最新构建，新版 Tailwind DOM 中 29 个图标全部生效，`metacubexd` 保留，配置哈希与 sing-box PID 不变；连续运行 hash 稳定
- 已在 OpenWrt aarch64 实机验证初始配置生成函数：安装时输入的 API secret 同时写入两个 API、无占位符、无 providers、30 个 outbounds、`sing-box check` 通过；模拟订阅 URL 导入后 provider 为 `sub`、16 个策略组引用正确且不存在任何 bootstrap 直连回退
- 已在 OpenWrt aarch64 实机临时增加第二个 LAN 地址 `192.168.253.1/24` 并重启 sing-box：`inet4_local_address_set` 自动同时包含原 LAN、WAN 和第二个网段，入口链没有 `iifname "br-lan"` 单接口限制；删除地址并重启后第二网段自动从集合移除，配置哈希始终不变
- 已在 OpenWrt aarch64 实机验证规则更新器：20 个 remote 规则下载到 `/tmp` 后整体验证通过并迁移为 local；第二次运行继续原子更新且配置哈希/PID 不变；人为让一个下载失败时 live 规则哈希、配置和 PID 全部不变
- x86_64 走同一段 POSIX Shell 逻辑，仅 sing-box 资产名/SHA256/架构检测不同；尚未在真实 x86_64 OpenWrt 设备上做整机实装
- Debian / Ubuntu 分支已加入 systemd 服务、apt 依赖、systemd 路径卸载/回滚逻辑，并通过 POSIX Shell 语法与仓库自检；当前构建环境没有 Debian/Ubuntu 实机或 systemd 虚拟机，**尚未做真机 full 实装验证**

## 文件结构

```text
install.sh                      安装器入口（通用 POSIX sh）
config/config.example.json      无订阅初始模板（安装时输入并写入 API secret）
assets/init/sing-box.init       OpenWrt procd 服务
assets/systemd/                 Debian/Ubuntu systemd 服务与等待 WAN 辅助脚本
assets/debian/                  Debian/Ubuntu cron.d 备份与规则更新任务
assets/rules/singbox-install-update-rules  手动规则更新器（不创建定时任务）
assets/luci/                    LuCI 页面、helper、menu、ACL
assets/backup/backup.sh         每日配置备份脚本
assets/sysctl/99-singbox.conf   IPv4/IPv6 forwarding
assets/schema.json              sing-box JSON schema
assets/ui-base/                 原始 Yacd 静态 UI（含 metacubexd 入口）
assets/dashboard-base/          原始 dashboard 静态 UI
assets/yacd/                    图标、CSS、group-icons.json、Qure 声明
checksums.txt                   release 资源校验和
tests/repo-check.sh             仓库自检脚本
```
