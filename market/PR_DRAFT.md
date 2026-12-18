# `dsh-go-market` 投稿 PR 草稿

## 提交前前置检查

1. 在 `plugin/` 目录完成 npm 公开发布：
   ```sh
   cd plugin
   npm publish --access public --ignore-scripts
   npm view dsh-native-root name version repository dist.integrity --json
   ```
2. Fork `https://github.com/ccch1mneyyy/dsh-go-market`，将 `market/dsh-native-root.json` 复制为：
   `plugins/dsh-native-root.json`
3. 在市场仓库根目录运行单文件在线预检（**必须返回 passed**）：
   ```sh
   npm ci --ignore-scripts
   node scripts/check.mjs plugins/dsh-native-root.json
   ```
4. 向 `ccch1mneyyy/dsh-go-market` 的 `main` 分支提交 **仅包含这一个新增文件** 的 PR。

---

## PR 标题

`feat: add dsh-native-root@1.0.0`

## PR 正文草稿

```markdown
### Summary
- Add `dsh-native-root@1.0.0` to `plugins/dsh-native-root.json`.
- Companion DSH Go plugin for the open-source Magisk / KernelSU / APatch module (`114514Qwe-hue/dsh-native-root`).
- Detects true-root Ubuntu chroot vs non-root PRoot sandbox (`Uid`/`CapEff`), renders a bilingual native status strip/panel + 3-step setup guide, and exposes `android_host_exec` via `/usr/local/bin/android-sh`.

### Verification Checklist
- [x] Published exact version `1.0.0` on npm with MIT license (`dsh.bundle.patch` -> `./cordis.patch.yml`)
- [x] Passed `node sdk/plugin-kit/bin/check.mjs plugin --load` (zh & en, exit 0)
- [x] Passed `node scripts/check.mjs plugins/dsh-native-root.json` in `dsh-go-market`
- [x] No forbidden fields (`tier`, `risk`, `integrity`, `dshGo`, `platforms`) in submission JSON
- [x] No silent binary downloads or preinstall/postinstall lifecycle scripts in npm package
```
