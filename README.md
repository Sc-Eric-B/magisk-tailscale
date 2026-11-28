# Tailscale Integrated

当前分发包：[下载 v3.1.1（arm64）](dist/Tailscale-Integrated-v3.1.1-ts1.98.8-arm64.zip?raw=true)。[SHA256](dist/Tailscale-Integrated-v3.1.1-ts1.98.8-arm64.zip.sha256) · [验证报告](dist/TEST-REPORT-v3.1.1.md)。

当前模块源码位于 `full-module/`，请使用上述安装包或指定构建脚本。仓库根目录若保留旧版脚本，它们属于历史版本，不用于构建 v3.1.1。

v3.1.1 新增 Tailscale 目标策略规则的检查与恢复，修复路由表存在但缺少对应策略规则时节点 IP 不通的问题。

独立 arm64 Android root 模块：开机运行 Tailscale、实时同步节点系统 hosts、可选同步 CMFA 覆写。支持全新安装，不含账号、授权密钥和任何设备的登录状态。

- `full-module/`：唯一维护的模块源码，包括旧版迁移兼容逻辑。
- `dist/`：当前安装包、SHA256、文件清单和验证报告。
- `tools/build-full-module.py`：可重复打包，校验组件哈希及 ZIP 布局。
- `tests/`：名称解析、CMFA 事务、安装器和迁移测试。
- `.test-deps/`：本地测试依赖，不进入安装包。

安装、首次授权、适用条件和回退请阅读 [模块说明](full-module/README.md)。其他手机需自行登录，不能复制现有手机的状态文件。当前实机验证环境为小米 14 / Android 16 / SuKiSU；跨机型兼容仍需设备验证。

2026-10-24：旧 mdns15 + hosts v0.2.0 组合出现过公众号图片加载异常，停止并恢复名称同步后暂时恢复，根因尚未确定；完整包的相同名称同步逻辑也需要验证。详见 [排查记录](docs/WECHAT-INCIDENT-2026-10-24.md)。

构建：`python tools/build-full-module.py`。

测试：`python -m unittest discover -s tests -p "test_*.py" -v`。当前测试使用 Windows Git shell/awk 和 Python jq；其环境桩不能验证 Android SELinux 或真实 root 安装流程。
