# dsh-native-root

DSH Go 官方市场配套插件，配合同名 Magisk / KernelSU / APatch 模块使用：

- 自动探测当前运行环境是「真 Root 在线」「模块需升级」还是「官方 PRoot 沙盒」。
- 在原生面板与工具卡中提供 3 步安装向导、Release 下载直链、SHA-256 核验提示与连接参数复制。
- 在真 Root 在线状态下提供 `android_host_exec` 工具，通过 `/usr/local/bin/android-sh` 安全桥接宿主 Android 命令（明确提示 Binder 边界与高危路径警告）。

仓库主页：<https://github.com/114514Qwe-hue/dsh-native-root>
