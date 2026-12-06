# OpenWrt FullCone NAT

为官方 OpenWrt 构建可独立安装的 FullCone NAT APK。使用同批官方 SDK，保留原版内核、firewall4 和 APK 软件源。FullCone 规则默认停用。

| 渠道 | 首批目标 |
| --- | --- |
| 官方最新正式版 | `x86/64`、`rockchip/armv8` |
| 官方主线 SNAPSHOT | `x86/64`、`rockchip/armv8` |

R66S 和 NanoPi R2S 从同一固件批次的 `rockchip/armv8` Release 选包。请同时匹配设备的 **目标、固件 revision 和完整内核 ABI**。每批 APK 均有签名和 SHA-256 清单。正式版、主线 SNAPSHOT 分开发布，历史批次保留原标签。

| APK | 用途 |
| --- | --- |
| `kmod-nft-fullcone` | 内核中的 FullCone 表达式 |
| `libnftnl11` | FullCone 表达式的 Netlink 支持 |
| `nftables-json` | 原版 firewall4 使用的 nft 命令，含 FullCone 支持 |
| `luci-app-fullcone` | 可选的 LuCI 配置页 |
| `luci-i18n-fullcone-zh-cn` | 简体中文翻译 |

## 安装

1. 运行 `ubus call system board` 和 `apk list --installed --manifest kernel`。根据输出，在 [Releases](https://github.com/Aethersailor/openwrt-fullcone/releases) 选择对应的目标、revision 和内核 ABI。
2. 把同一批的 5 个 APK、`manifest.json`、`SHA256SUMS`、`openwrt-fullcone.pem`、`install.sh` 和 `fullcone` 放进路由器上的同一个临时目录。
3. 切换到该目录，运行以下命令。脚本核对设备和批次，校验签名，并通过一次 APK 事务安装所选软件包。核心包的依赖继续使用官方软件源。

```sh
sh install.sh
# 安装核心包、官方 LuCI 和简体中文 FullCone 页面
sh install.sh --luci
```

## 启用与停用

在 LuCI 打开 **网络 → 防火墙 → 全锥形 NAT（FullCone）**。填写启用了 IPv4 masquerade 的 WAN 防火墙区域、允许使用 FullCone 的 LAN IPv4 地址或网段，以及独立的外部 UDP 端口池。没有安装 LuCI 时，可使用 Release 中的同一个配置程序。

```sh
sh fullcone enable wan 192.168.1.50/32 40000-44999
sh fullcone status
sh fullcone disable
```

示例中的 LAN 地址和端口池应根据实际网络调整。端口池需避开既有 UDP 端口转发、UPnP 分配范围和路由器 WAN 服务端口。使用自定义 WAN SNAT 的设备应先核对规则优先级。

程序在 WAN 源 NAT 链的 masquerade 之前添加规则，在目的 NAT 链的现有端口转发之后处理回包，并只放行转发到所选 LAN 的映射。应用时先通过 `fw4 check`，再提交配置和重载。原版内核只有一个 conntrack 通知器槽。模块优先为 ctnetlink 保留该槽，依靠查找时回收 FullCone 映射。 [conntrack 兼容性背景](https://github.com/immortalwrt/immortalwrt/issues/2496)

## 固件升级和回退

升级前先停用 FullCone。升级完成后安装与新固件完全匹配的批次，再重新启用。主线 SNAPSHOT 滚动后，旧批次的官方依赖仍须可用。GitHub Release 附件用于手动安装。

回退时先停用规则并确认防火墙重载成功，再用官方软件源恢复 `nftables-json` 和 `libnftnl11`。最后按需卸载 LuCI 配套包和 `kmod-nft-fullcone`。

## 构建和来源

[Actions](https://github.com/Aethersailor/openwrt-fullcone/actions/workflows/build.yml) 定时从官方入口发现最新正式版和主线 SNAPSHOT，也支持手动选择渠道和目标。已发布的同批软件包会跳过。每个目标独立构建。输入以 OpenWrt 构建公钥签名的校验文件、SDK SHA-256 和 feed 提交锁定。发布前核对 APK 架构、kmod 的完整 `kernel=` 依赖和模块 vermagic。修改目标可更新 `targets.json`，并核对 SDK、模块配置和实机兼容性。

- 内核实现使用 [nft-fullcone](https://github.com/fullcone-nat-nftables/nft-fullcone/tree/07d93b626ce5ea885cd16f9ab07fac3213c355d9)，按 GPL-2.0-only 发布。内核 API 补丁及两套用户态补丁来自 ImmortalWrt，经 [akorshun/fullcone-openwrt](https://github.com/akorshun/fullcone-openwrt/tree/25dda6e742d8aa59143a12f3952d75b2d823d570) 适配到官方 SDK。端口池支持使用 [ImmortalWrt 的修复](https://github.com/immortalwrt/immortalwrt/commit/d42cc475c60e12a2031d0f39c02e7a265458eb56)。
- 三个核心包的 SDK 构建流程参考 [jesset 的 x86/64 工作流](https://github.com/jesset/fullcone-openwrt/blob/7fe48aa99daaa392d70573e1497d3a8b77dc012e/.github/workflows/build-25.12.6-x86-64.yml)。
- 本仓库的构建脚本和 LuCI 配置页使用 Apache-2.0。原始包配方和补丁保留各自许可证。Release 清单记录对应的 SDK、OpenWrt、feed 和本仓库提交。
