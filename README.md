# OpenWrt FullCone NAT

> 本仓库保留历史源码和 Release。OpenWrt 主线 SNAPSHOT 的 FullCone APK 由 [OpenWrt 软件源](https://github.com/Aethersailor/openwrt-package-feed#fullcone) 构建和发布。

为官方 OpenWrt 提供 IPv4 和 IPv6 的 UDP FullCone NAT。每批 APK 使用对应的官方 SDK 构建，防火墙规则由原版 firewall4 加载。两个开关默认停用。

| 渠道 | 目标 |
| --- | --- |
| 官方最新正式版 | `x86/64`、`rockchip/armv8` |
| 官方主线 SNAPSHOT | `x86/64`、`rockchip/armv8` |

R66S 和 NanoPi R2S 使用 `rockchip/armv8` 批次。根据设备的目标、固件 revision 和完整内核 ABI 选包。每批 APK 均有签名和 SHA-256 清单。

| APK | 用途 |
| --- | --- |
| `kmod-nft-fullcone` | 内核中的 FullCone 表达式 |
| `libnftnl11` | FullCone 表达式的 Netlink 支持 |
| `nftables-json` | 支持 FullCone 的 `nft` 命令 |
| `luci-app-fullcone` | 配置页面和双栈规则管理 |
| `luci-i18n-fullcone-zh-cn` | 简体中文翻译 |

## 安装

1. 运行 `ubus call system board` 和 `apk list --installed --manifest kernel`，在 [Releases](https://github.com/Aethersailor/openwrt-fullcone/releases) 选择匹配批次。
2. 将同批次的五个 APK、`fullcone`、`install.sh`、`manifest.json`、`openwrt-fullcone.pem` 和 `SHA256SUMS` 下载到同一目录。
3. 从该目录运行安装脚本。脚本核对固件、架构、内核依赖、校验值和签名。

```sh
sh install.sh
# 安装核心包、LuCI 配置页和简体中文
sh install.sh --luci
```

## 启用与停用

在「网络 → 防火墙 → 全锥形 NAT（FullCone）」独立控制 IPv4 和 IPv6。IPv4 开关作用于启用了 `masq` 的区域，IPv6 开关作用于启用了 `masq6` 的区域。IPv6 已使用公网前缀直接路由时，可继续使用该路由方式。

点击「保存并应用」后，插件在后台重载防火墙。重载命令返回后，插件会核验 FullCone 规则，页面随即列出规则实际生效的区域。等待期间可以刷新页面。应用失败时，页面会重新读取防火墙状态，并向有写入权限的用户显示错误详情。

安装 `luci-app-fullcone` 后也可用命令行操作。下例启用 IPv4，关闭 IPv6。

```sh
/usr/libexec/fullcone apply 1 0
/usr/libexec/fullcone status
/usr/libexec/fullcone disable
```

从 Release 单独下载 `fullcone` 时，可用 `sh fullcone` 执行同一套命令。首次应用会注册 fw4 使用的规则脚本。

规则仅对 UDP 建立全锥形映射，沿用对应地址伪装规则的源地址和目的地址限制。防火墙重载时重新生成规则，现有端口转发继续按原顺序处理。升级旧版插件后，页面会显示旧 IPv4 地址和端口范围规则的加载状态。保存设置会撤下旧规则。勾选 IPv4 将改用区域规则，保持未勾选将停用 IPv4 全锥形 NAT。

## 固件升级和回退

将设备的 FullCone 软件源换为目标固件匹配的批次后，可通过 `apk` 安装套装。使用 `owut` 时，将目标批次的私有索引和签名公钥交给允许该源的自建 ASU。通过 `owut blob` 核对目标源与版本。

回退前停用 FullCone 并确认防火墙重载成功，再从官方源恢复 `nftables-json` 和 `libnftnl11`，按需卸载 LuCI 配套包与内核模块。

## 构建和来源

[GitHub Actions](https://github.com/Aethersailor/openwrt-fullcone/actions/workflows/build.yml) 定时检查官方 SDK 和 ImmortalWrt 的 FullCone 补丁。正式版对应 ImmortalWrt 同系列分支，主线 SNAPSHOT 对应 `master`。源提交固定后再构建，SDK、相关补丁或本仓库配方发生变化时发布新批次。发布完成后由私有源工作流同步索引。

每个 APK 单独定版。构建时对照同渠道、同目标最近发布的签名包，比较安装文件、权限、依赖和安装脚本等内容。内容相同且仍高于同版官方包时，直接复用原签名 APK，清单中的 `reused_from` 记录来源批次。同一上游版本的底层包有变化时递增修订号，内核 ABI 依赖变化也会更新内核模块包。LuCI 主包和中文包分别比较，单改翻译只更新中文包。

内核模块跟随 ImmortalWrt 锁定的 [nft-fullcone 源码](https://github.com/fullcone-nat-nftables/nft-fullcone) 和相关补丁，保留官方 OpenWrt 单通知器内核的 [conntrack 适配](https://github.com/Aethersailor/openwrt-fullcone/blob/main/package/fullconenat-nft/patches/020-preserve-conntrack-notifier.patch)。`libnftnl` 和 `nftables` 采用对应官方 SDK 中的版本和打包配方，并应用 ImmortalWrt 的 FullCone 补丁。

源码适配参考了 [akorshun/fullcone-openwrt](https://github.com/akorshun/fullcone-openwrt)，SDK 构建流程参考了 [jesset/fullcone-openwrt](https://github.com/jesset/fullcone-openwrt)。Release 清单记录 SDK 校验值、OpenWrt 提交、ImmortalWrt 补丁出处和本仓库提交。
