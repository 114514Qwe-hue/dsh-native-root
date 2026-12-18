# 上游双仓库契约锁定（Upstream Contract）

> 本文档基于 Phase 0 对 `ccch1mneyyy/dsh-Go` 与 `ccch1mneyyy/dsh-go-market` 浅克隆源码的实地审计生成，作为 `dsh-native-root` 全工程实现的唯一事实基线。

---

## 1. DSH Go 运行时与 Android 目录布局

依据 `dsh-Go` 源码实证：

| 项 | 上游实证事实 | 源码依据 |
|---|---|---|
| Android 包名 | `io.github.ccch1mneyyy.dsh_app`（支持 `applicationIdSuffix` 变体后缀，探测需兼容 `io.github.ccch1mneyyy.dsh_app*`） | `app/android/app/build.gradle.kts` |
| App 私有 rootfs 路径 | `/data/user/0/<pkg>/files/runtime/rootfs`（即 `context.filesDir/runtime/rootfs`） | `app/.../files/GuestFiles.kt`, `app/.../runtime/RuntimeInstaller.kt` |
| 版本标记文件 | `/data/user/0/<pkg>/files/runtime/rootfs.version` 与容器内 `/etc/dsh-app/runtime.json` | `app/.../runtime/RuntimeInstaller.kt`, `runtime/lib/rtbuild.py` |
| 发行版基线 | Ubuntu `24.04.5` (`arm64`), Node `24.22.3`, DSH `0.3.0-rc.2`, pnpm `11.28.5` | `runtime/build-runtime.sh` |
| Node / DSH 路径 | `/opt/node/bin/{node,npm,npx,corepack}`（软链至 `/usr/local/bin/`），`/opt/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js`，`/usr/local/bin/dsh` | `runtime/lib/rtbuild.py` |
| `/usr/local/bin/dsh` 行为 | `dsh web`（及安全模式）使用 `exec /opt/node/bin/node --import=/opt/dsh-go/local-web.mjs .../bin.js "$@"`；其余子命令直接执行 `bin.js` | `runtime/lib/rtbuild.py`, `runtime/boot/local-web.mjs` |
| `dsh-go-bridge` 位置 | `/opt/dsh-go/dsh-go-bridge/`，通过 `/etc/dsh-app/dsh-web.patch.yml` 在 `--patch` 时加载 | `runtime/lib/rtbuild.py`, `runtime/bridge/dsh-go-bridge/cordis.patch.yml` |
| PRoot / Tawcroot 硬链接模拟 | 若用户曾在 PRoot/Tawcroot 下运行，rootfs 可能包含指向 `<rootfs>/root/.l2s/` 的宿主绝对路径软链，或目标为 `tawcroot:link:<token>`（指向 `<rootfs>/../tawcroot/link/<token>`）的伪软链 | `app/.../runtime/L2sMigration.kt`, `app/.../runtime/TawcrootLinks.kt` |

**工程影响**：
1. 拷贝 rootfs 至 `/data/local/dsh-chroot` 后，需检查并修复或提示遗留的 `tawcroot:link:*` 与原 app `.l2s` 绝对路径软链（`tawcroot` 对象可随同转换还原，`.l2s` 目标可将旧 `<src_rootfs>/root/.l2s` 前缀转换为真文件或新路径），避免复制后部分硬链接文件悬空。
2. `/opt/node/bin`（及可选 `/opt/python/bin`）已在 `/usr/local/bin` 建有软链，但确保 `/etc/profile`、`/root/.bashrc` 及 Dropbear `DEFAULT_PATH` 包含 `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/node/bin:/opt/python/bin` 更稳妥。

---

## 2. DSH Go SSH 托管模式协议

依据 `app/lib/remote/ssh/` 与 `packages/dartssh2/`：

| 机制 | 实际行为 | 源码依据 |
|---|---|---|
| SSH 客户端实现 | 内置 vendored `dartssh2`；支持密码与私钥（OpenSSH / PEM 格式的 Ed25519、RSA、ECDSA） | `app/lib/remote/ssh/ssh_transport.dart`, `app/lib/l10n/parts/remote_zh.arb` |
| 主机密钥校验（TOFU） | 首次连接展示 `SHA256:<base64>` 指纹供用户确认并持久化；后续若指纹变化直接断开报错 `hostKeyMismatch` | `app/lib/remote/ssh/ssh_link.dart` |
| SSH 压缩 | `SshHostConfig.compression` 默认 `true`，若服务端不支持则自动回退无压缩 | `app/lib/remote/ssh/ssh_host_config.dart`, `remote_zh.arb` |
| 命令执行方式 | 通过 SSH `exec` 通道执行非交互式 `sh -lc '<escaped>'`（`loginShell`） | `app/lib/remote/ssh/remote_shell.dart`, `ssh_transport.dart` |
| 托管启动命令（`managed`） | 执行 `$N $launchCommand --host 127.0.0.1 --port 0 --no-open </dev/null >>"$D/web.log" 2>&1 &`，记录到 `~/.dsh-app-remote/{web.pid,web.log,web.cmd,web.st}` | `app/lib/remote/ssh/remote_bootstrap.dart` |
| 默认 vs 自定义启动命令 | 默认 `launchCommand = "dsh web"`（自动扫描 `$HOME/.local/bin`、`/usr/local/bin` 等）；填 `/usr/local/bin/dsh web` 则直接执行该绝对路径；若需在 SSH 会话启用原生插槽桥接，可附带 `--patch /etc/dsh-app/dsh-web.patch.yml` | `remote_bootstrap.dart`, `ssh_host_config.dart`, `hosts.md` |
| 进程存活探测 | 依赖容器内 `/proc/<pid>/stat`（或 `ps -p`）、`kill -0`、`nohup`、`grep -E`、`sed`、`tail` | `remote_bootstrap.dart` |
| 流量转发 | `SshHostLink` 通过 `transport.openTunnel('127.0.0.1', endpoint.port)`（SSH `direct-tcpip`）建立本地端口转发，访问 `127.0.0.1:<port>` 上的 DSH HTTP/WebSocket 服务 | `ssh_link.dart`, `local_forward.dart` |
| SFTP 使用情况 | `packages/dartssh2` 内置 SFTP 模块，但 `app/lib/` 当前未调用 SFTP；工作区文件读写由 DSH Web API 完成。编译静态 `sftp-server` 可保障第三方 SSH/SFTP 工具及未来兼容性 | `app/lib/`, `packages/dartssh2/` |

**工程影响**：
1. **Dropbear 必须开启 `DROPBEAR_SVR_LOCALTCPFWD 1`**（且运行参数**绝对不能**加 `-j`），否则 DSH Go 无法打通 `direct-tcpip` 隧道。
2. **主机密钥必须持久化在 `/data/adb/dsh-native-root/`**，避免模块升级或重装后触发 DSH Go 的 `hostKeyMismatch` 拦截。
3. 容器 `/proc` 必须正确挂载，否则 `RemoteDshBootstrap` 的 `_st()` 与进程复用校验失效。

---

## 3. DSH Go 插件开发契约（`sdk/plugin-kit/` & `docs/plugins/`）

依据 `sdk/plugin-kit/` 与 `docs/plugins/`：

| 规范项 | 真实约束 |
|---|---|
| 包形式 | ESM (`"type": "module"`) npm 包；`package.json` 必须含 `"dsh": { "bundle": { "patch": "./cordis.patch.yml" } }` |
| `cordis.patch.yml` | `- insert: [ { id: ..., name: <与 package.json.name 完全一致> } ]` |
| `engines` 声明 | `"node": ">=22.19"`，`"dsh": ">=0.2.1-rc.2 <0.3.0-0 || >=0.3.0-alpha.1 <0.4.0-0"`；工具插件可声明 `peerDependencies["@deepseek-ai/dsh-tools"]`（但不得强依赖未发布的 `@dsh-go/plugin-kit` 作为运行时依赖） |
| 入口导出 | `export const name = '<pkg>'`；`export const inject = ['tools']`（**严禁**把 `'dshGo'` 放进顶层 `inject`）；在 `apply(ctx)` 内通过 `ctx.inject(['dshGo'], ...)` 注册原生插槽（严禁 `'dshGo?'`） |
| `package.json.dshGo`（v1） | `v: 1`（必填），`contributes`（必填）；支持插槽：`composer.actions`（最多 2，label ≤ 10）、`message.actions`（最多 2，label ≤ 12）、`composer.strip`（最多 1，text ≤ 24）、`panels`（最多 4，title ≤ 16）、`composer.tools`（最多 2，label ≤ 8）、`session.actions`（最多 2，label ≤ 12）、`turn.note`（最多 1）；跨插槽 `id` 全局唯一；总大小 ≤ 16 KiB |
| 图标枚举 | 必须使用 `sdk/plugin-kit/schema/view.schema.json` 白名单中的 162 个图标名（如 `terminal`、`server`、`wrench`、`check`、`warning`、`info`、`bolt` 等；无 `lock`/`key`/`shield`） |
| 视图与工具卡边界 | 工具卡通过 `defineTool` 的 `output.presentationMeta` 返回 `{ "dsh-go/view": view }`（≤ 8 KiB，≤ 40 节点，≤ 6 层，只用稳定 v1 组件，**不可放按钮/confirm/数据绑定**）；面板视图 ≤ 32 KiB，≤ 120 节点，≤ 8 层；不支持 `pets`/`bubbles`/系统通知/后台常驻/跨 App 悬浮窗等未实现字段 |
| 动作效果白名单 | `insert`、`command`、`open`（`panel:<id>`）、`link`（仅 `https://`）、`toast`（≤ 40 字）、`copy`（≤ 8000 字）、`refresh`、`patch`；3 秒内返回（耗时操作用 `deferred`） |
| 本地校验命令 | `node <dsh-Go>/sdk/plugin-kit/bin/check.mjs <plugin-dir> --load` 必须返回退出码 `0` |

---

## 4. 官方市场准入与静态风控契约（`dsh-go-market`）

依据 `dsh-go-market/README.md`、`schema/plugin.schema.json`、`scripts/core.mjs` 与 `scripts/ohos-scan.mjs`：

| 检查维度 | 具体规则 |
|---|---|
| PR 提交文件 | 仅允许在 `plugins/<包名>.json` 新增或修改**单个**清单文件；`additionalProperties: false`，仅允许 `name`、`version`、`title`（必含 `en`，推荐 `zh`，键全小写）、`summary`、`category`（10 选 1，如 `tools`）、可选 `tags`（最多 4 项，18 选 0–4，如 `["android", "remote", "dev"]`）、`keywords`（最多 8 项）、`screenshots`（最多 4 个 HTTPS URL）、`homepage`（HTTPS URL） |
| 严禁提交字段 | `tier`、`risk`、`integrity`、`dshGo`、`platforms` 等均不可写入市场清单 JSON |
| npm 版本与包要求 | 精确 SemVer（如 `1.0.0`，无 `^`/`~`/`latest`）；公开 npm 发布；OSI 开源许可（如 `MIT`）；压缩/展开体积 ≤ 50 MiB；不含符号链接/硬链接、反斜杠、末尾点空格、冒号或大小写路径冲突 |
| 原生适配判定（`adapted`） | 必须同时通过 `manifest.schema.json` 且至少含 1 个原生插槽或源码引用 `dsh-go/view` / `dsh-go/media`；否则标记 `not-adapted` |
| 静态风控等级与标签 | **High（放行但警告）**：`install-scripts`（`preinstall`/`install`/`postinstall`）、`native-code`（`.node`/`.so`/`.wasm`/ELF/MZ/Mach-O/`binding.gyp`）；**Medium**：`shell`（`.sh` 或 `child_process`/`execSync`/`execFile`/`spawn`/`spawnSync`/`exec(`/`system(`）、`filesystem`（`writeFile`/`mkdir`/`rm`/`unlink` 等写删改 API）、`obfuscated`（>100 KiB 且超长行/`_0x`/eval）；**Low**：`network`（`fetch(`/`https?://`/`wss?://` 等）、`not-adapted` |
| 市场本地校验 | 在 `dsh-go-market` 根目录运行 `node scripts/check.mjs plugins/<name>.json`（或离线调用 `core.mjs` 的 `validateEntry` / `inspect` 测试 tarball） |

**工程影响**：
- 插件包内**严禁**携带 `.sh` 脚本、ELF 二进制或 `postinstall`/`install` 生命周期脚本（避免触发 `high` 级风险 `native-code` / `install-scripts`）。
- 插件源码不进行压缩混淆，不使用 `writeFile` 等写删 API（只读 `/proc/self/status`、`fs.statSync` 与执行 `/usr/local/bin/android-sh`），将风险控制在最低且合理可审计的程度（仅 `shell` 与说明文档中的 `https://` 链接导致的 `network` 提示，或在工具卡片中使用 `link` 效果而不触发无谓静态告警）。
