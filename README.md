# dsh-native-root

**Magisk / KernelSU / APatch 通用模块 + DSH Go 官方市场配套插件**

为已 Root 的 `arm64` Android 设备部署一套「**隔离拷贝 Ubuntu rootfs + 仅本机 `127.0.0.1` 监听的静态 Dropbear SSH + 低功耗按需启动**」环境，让 **DSH Go** 通过 SSH 托管模式连接本机回环地址，获得 100% 原生 Linux 真 Root 能力（完整内核 Capabilities、真实 `apt`/进程树/Docker 级原生二进制工具兼容，同时不原地修改 DSH Go App 私有目录）。

---

## ⚠️ 真 Root 风险声明（必读）

- 本项目开启的是 **Linux 内核真 Root 环境**（`Uid=0` 且 `CapEff` 非零），**不再受 PRoot 用户态沙盒限制**。
- 容器默认启用安全挂载隔离模式（`SAFE_MOUNT=1`）：仅私有挂载必要伪文件系统、`/sdcard` 与 `/data/local`，**绝不将宿主机 `/` 整根 `--rbind` 进容器**。
- 若您启用 `SAFE_MOUNT=0` 或通过 `/usr/local/bin/android-sh`（基于 `nsenter -t 1 -m`）操作宿主机系统命令，请切勿随意删除或覆盖 `/system`、`/vendor`、`/data/adb` 等关键系统目录。
- 所有模块二进制（`dropbearmulti`、`sftp-server`）均由 GitHub Actions 基于官方上游源码与 `aarch64-linux-musl` 全静态透明编译，并经 `qemu-aarch64-static` 实测验收，**仓库不提交任何黑盒二进制**。

---

## 🚀 零命令安装指南（5 分钟上手）

1. **下载模块与校验**
   - 前往 [GitHub Releases](https://github.com/114514Qwe-hue/dsh-native-root/releases/latest) 下载 `dsh-native-root-arm64.zip` 与 `SHA256SUMS.txt` 并核对哈希。
   - 国内网络如遇 GitHub 下载缓慢，可自行通过模块/插件预留的镜像环境变量槽位配置加速镜像（本项目严禁硬编码不可控第三方公共代理）。
2. **安装并开机初始化**
   - 确保已在手机上打开过一次 **DSH Go**，让 App 完成本机 Ubuntu 运行时解压。
   - 在 **Magisk / KernelSU / APatch** 刷入 `dsh-native-root-arm64.zip`（刷入耗时 < 3 秒）并重启手机。
   - 开机解锁后，后台 `service.sh` 会自动拷贝独立容器到 `/data/local/dsh-chroot`、生成持久化密钥、导出连接参数到 `/sdcard/Download/DSH-Root/`，并在 `127.0.0.1:2222` 启动低功耗 Dropbear（空载约 1–3 MB 内存，**不会开机预启动 `dsh web`**）。
3. **在 DSH Go 添加 SSH 主机**
   - 打开 DSH Go → 切换主机 → **添加 SSH 主机**：
     - **主机**：`127.0.0.1`
     - **端口**：`2222`（若与本机其他 SSH 冲突会自动顺延，见 `/sdcard/Download/DSH-Root/DSH_Go_填写参数.txt`）
     - **用户名**：`root`
     - **登录方式**：私钥 → 从文件导入 `/sdcard/Download/DSH-Root/dsh_root_id_ed25519`
     - **实例管理**：托管启动
     - **启动命令**：`/usr/local/bin/dsh web`（如需同时启用原生插件插槽桥接，填 `/usr/local/bin/dsh web --patch /etc/dsh-app/dsh-web.patch.yml`）
   - 导入私钥后，可点击管理器「操作」按钮、WebUI 面板或执行 `su -c "sh /data/adb/modules/dsh_native_root/ctl.sh clean-key"` 清理共享存储上的明文私钥。

---

## 🛠️ 日常控制与省电管理

| 方式 | 用途 |
|---|---|
| 管理器「操作」按钮 | 非交互智能调度：未初始化自动初始化；Dropbear 未起则拉起；运行中 `dsh`/`node` 自动省电停机并清理明文私钥 |
| KernelSU / APatch WebUI | 本地暗色面板实时查看挂载、内存占用、一键复制参数、切换 `SAFE_MOUNT` |
| CLI：`ctl.sh <cmd>` | 支持 `status` / `init` / `stop-dsh` / `restart-ssh` / `clean-key` / `update-dsh` / `set-safe-mount <0\|1>` |

---

## 🔍 与社区方案定位差异

| 维度 | `dsh-root-bridge` 等命令桥方案 | `dsh-native-root`（本项目） |
|---|---|---|
| DSH 引擎执行环境 | 仍运行在 App 官方 PRoot 沙盒内 | 整体运行在真 Root Ubuntu chroot 内，零 `proot` `ptrace` 性能损耗 |
| 通信与隔离 | 通过 Socket/脚本向宿主机转发单条命令 | 标准 SSH 回环托管 (`127.0.0.1:2222`) + Dropbear 本地端口转发 + `SAFE_MOUNT=1` 隔离 |
| 二进制与权限保障 | 依赖外部预编译或脚本注入 | GitHub Actions 透明静态编译 + QEMU 验证 + 卸载防误删挂载守卫 |

---

## 🔧 透明源码构建与本地测试复现

```sh
# 1. 运行模块卸载守卫与 module.prop 特殊字符单测
sh scripts/test-uninstall-guard.sh

# 2. 在 Linux 上交叉编译全静态 arm64 Dropbear + sftp-server
bash scripts/build-static-bins.sh module/bin

# 3. 校验 LF 与 POSIX 语法并打包模块 zip
sh ./build.sh dist

# 4. 运行配套插件单测与打包预检
cd plugin && npm test && npm pack --dry-run
```

真机刷入后，可通过一条 Root 命令运行全部 8 项验收测试：
```sh
su -c "sh /path/to/verify-device.sh"
```
