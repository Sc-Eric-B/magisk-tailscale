# Tailscale Integrated v3.1.1

v3.1.1 修复“后台在线、Tailscale ping 能经 DERP 到达节点，但普通流量走 Wi-Fi”的规则缺失问题。守护进程每约 5 秒检查优先级 12500 的 IPv4 `100.64.0.0/10` 和 IPv6 `fd7a:115c:a1e0::/48` 目标规则，表 52 存在 tailscale0 路由时补回缺失规则。发现该优先级被其他规则占用则报告冲突，不覆盖。停用时只尝试删除本次开机由本模块补建的精确规则。

此恢复逻辑覆盖 Tailscale 地址段，不重建任意子网路由或出口节点策略。它没有改变公网默认路由或 DNS。其他 root 网络模块、Android 系统或 VPN 仍可能影响实际选路；安装后需分别验证 Clash 开关及 Wi-Fi/移动网络切换。

这是可独立安装的 arm64 Android root 模块，不限定小米型号，不依赖旧模块或 Tailscale App。目标安装环境为 Magisk / KernelSU / SuKiSU；当前实机证据来自小米 14、Android 16、SuKiSU，其他机型和 root 实现仍需验证。32 位 ARM、x86/x86_64 和无 root 手机不在此包支持范围。

手机内核需要 TUN、可用的网络路由及 hosts bind mount 权限。安装器检查架构、组件执行、必要命令和 init mount namespace；这些检查不能代替实际组网验证。

包内不含账号、授权密钥或固定节点列表。每台手机独立登录自己的网络，节点信息从本机守护进程读取。请勿把已安装手机的 `/data/adb/tailscale` 目录复制到别的手机，这会复制设备身份。

## 其他手机首次安装

1. 在 root 管理器安装 ZIP，重启手机。无需安装旧模块或 CMFA。
2. 在手机终端获得 root，执行：

```sh
su
sh /data/adb/modules/magisk-tailscaled/cli.sh up --accept-dns=false
```

3. 用浏览器打开显示的授权网址，将这台手机加入自己的 Tailscale 网络。每台新手机单独授权，不要把授权密钥写入分发 ZIP。
4. 查看下面的状态命令，等待出现实时同步时间。尚未登录时 hosts 不激活属于正常情况。
5. 后续开机自动启动，无需打开终端或 App。网络连接、账号会话和设备授权策略仍需有效。

CMFA 是可选功能：未安装时不影响 Tailscale 和系统 hosts。目前只自动写入 Android 主用户的 `com.github.metacubex.clash.meta` **2.11.33.Meta**。需在 CMFA 覆写的 DNS 中开启「使用 Hosts」，首次创建并保存覆写，然后退出覆写编辑页。不支持的版本不会修改其配置；未安装 CMFA 时，状态中的 CMFA WAIT 可以忽略。其他代理的名称解析需单独配置，不能据此保证兼容。

## 安装与升级

1. 保留当前能用的旧模块和辅助模块，直接在 SuKiSU 中安装本 ZIP。**不要先卸载原模块**，旧版卸载程序会删除登录状态。
2. 安装器按相同 ID `magisk-tailscaled` 升级旧模块，停用 `tailscale-hosts` 辅助模块，并归档已核对的旧通用开机脚本。不热切换守护进程。
3. 重启。首次启动转移辅助模块的 CMFA 管理记录，启动本包内守护进程和 hosts 同步。原 `/data/adb/tailscale/tailscaled.state` 原地保留，不复制到电脑、不输出内容。
4. 在手机 root 终端检查状态：

```sh
nsenter -t 1 -m -- sh /data/adb/modules/magisk-tailscaled/manager.sh status
```

应看到 Manager running、Daemon running、Worker running、Hosts active 和新同步时间。分别在 CMFA 停止、运行时测试 NAS 短名、完整域名、IP 和普通网站；再重启一次确认自动恢复。

5. 确认以上正常后，可在管理器移除已停用的 `tailscale-hosts` 辅助模块。新包使用独立数据目录，其卸载不会清除新包的 hosts/CMFA 管理记录。

首次全新安装尚未登录时，在 root 终端执行：

```sh
sh /data/adb/modules/magisk-tailscaled/cli.sh up --accept-dns=false
```

按终端显示的网址登录；原有登录正常时无需此步骤。查询连接可执行同一入口的 `status` 或 `ping sc-nas`。不要使用残留的旧 `/data/adb/tailscale/bin/tailscale` 作为本包入口。

## 行为

- 使用原包内已核对的 Android CLI 1.98.8，包含 arm64 daemon 和独立校验的 jq，无需联网下载组件。
- 显式沿用状态目录和 socket；守护进程故障每 5 秒检测并重启。发现已有 tailscaled 时拒绝重复启动。
- 只将 Tailscale 的 accept-dns 设置为 false，保留其他已保存连接偏好。无需 Android VPNService；CMFA 仍可使用其 VPN 模式。
- 每约 30 秒从真实 status JSON 生成全部节点的 FQDN 和不重名短名；系统 hosts 包含 IPv4/IPv6。失联保留最近映射，明确退出登录则撤回映射；不会从旧缓存伪装实时成功。
- 无 SmartDNS、无端口 53 劫持、无新增 iptables 规则。旧规则随重启消失，已归档的旧开机入口不再重建规则。
- CMFA 覆写只合并自管 hosts，优先 IPv4；保留订阅及其他字段、手工冲突和外部修改。需保持 DNS「使用 Hosts」开启。覆写编辑页打开时暂停写入；版本不匹配则暂停 CMFA 同步，系统 hosts 继续工作。
- CMFA 停止时只保存覆写，下次启动生效；运行时请求重新加载，不自动启动 VPN。运行中节点变更后的即时加载仍需实机验证；若未即时生效，停止再启动 CMFA。
- 使用自带 DoH、独立 DNS 或 DNS 缓存的其他应用，不保证读取系统 hosts。本包处理节点名称，不提供任意私有域的通用 DNS 转发。

## 目录与停用

`/data/adb/tailscale` 保存原身份、socket 和守护进程数据；`/data/adb/tailscale-integrated` 保存日志、同步/CMFA 管理记录和 `install-backup`。日志和私有记录为 root 权限，hosts 挂载源需可读取。

临时停止：

```sh
nsenter -t 1 -m -- sh /data/adb/modules/magisk-tailscaled/manager.sh stop
```

临时重新运行（前台；关闭终端可能结束进程，持久启动请重启）：

```sh
nsenter -t 1 -m -- sh /data/adb/modules/magisk-tailscaled/manager.sh run
```

管理器停用/卸载会停止本包并尝试撤回自管 hosts/CMFA 项；**保留登录状态和备份**。CMFA 文件正在编辑、版本变动或所有权不符时，恢复可能暂停，先检查 `cmfa/status` 再卸载。停用后不会自动重新启用旧脚本或旧辅助模块。

## 回退

安装后如未重启，可取消待更新，并将 `install-backup` 中的已归档通用脚本恢复到原路径、恢复辅助模块启用状态，再重启。不要在新版运行时启用旧辅助模块。

已经启动新版时，先用上面的 stop 命令确认清理完成，在管理器停用新版并重启；保留两个数据目录。恢复旧 mdns15 安装包及旧开机脚本需手动进行，不要执行旧版卸载脚本。原方案可能恢复已排查过的 DNS 问题。

## 验证范围

此前辅助版的系统 hosts 和全部节点 CMFA 同步已由你实机确认。完整包的安装接管、独立守护进程生命周期、重启恢复仍需安装后实机回归。本地测试不能替代 Android 的 SELinux、SuKiSU 安装行为和网络路由验证。
