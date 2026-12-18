import { RELEASE_ZIP_URL } from './env.js'

const CARD_MAX_BYTES = 8 * 1024

export function toolCard(build) {
  return (args, value) => {
    try {
      const json = JSON.stringify(build(args, value))
      if (json === undefined || Buffer.byteLength(json, 'utf8') > CARD_MAX_BYTES) return {}
      return { 'dsh-go/view': JSON.parse(json) }
    } catch {
      return {}
    }
  }
}

export function isEnLocale(locale) {
  return String(locale || '').toLowerCase().startsWith('en')
}

export function stateMeta(env, locale) {
  const en = isEnLocale(locale)
  if (env.state === 'native-root') {
    return {
      tone: 'good',
      labelZh: '真 Root 在线',
      labelEn: 'Native Root Active',
      bannerZh: `当前处于真 Root Ubuntu chroot（模块 v${env.moduleVersion || '1.0.0'}），android-sh 已就绪。`,
      bannerEn: `Running inside true-root Ubuntu chroot (v${env.moduleVersion || '1.0.0'}); android-sh ready.`,
    }
  }
  if (env.state === 'upgrade-needed') {
    return {
      tone: 'warn',
      labelZh: '模块需升级',
      labelEn: 'Upgrade Needed',
      bannerZh: '检测到内核 Root 能力，但模块版本过低或缺少 android-sh，建议更新并重启手机。',
      bannerEn: 'Kernel root detected, but module version is outdated or android-sh is missing.',
    }
  }
  return {
    tone: 'warn',
    labelZh: '官方 PRoot 沙盒',
    labelEn: 'PRoot Sandbox',
    bannerZh: '当前仍在免 Root PRoot 沙盒中（无内核 CapEff）。请按下方 3 步刷入模块并经 127.0.0.1 SSH 连接。',
    bannerEn: 'Currently inside non-root PRoot sandbox. Follow the 3-step guide below to enable true-root SSH.',
  }
}

export function stripData(env, locale) {
  const en = isEnLocale(locale)
  if (env.state === 'native-root') {
    return {
      text: en ? `Native Root v${env.moduleVersion || '1.0.0'}` : `真 Root 在线 · v${env.moduleVersion || '1.0.0'}`,
      icon: 'check',
      tone: 'good',
    }
  }
  if (env.state === 'upgrade-needed') {
    return {
      text: en ? 'Root module update needed' : '真 Root 模块需升级',
      icon: 'warning',
      tone: 'warn',
    }
  }
  return {
    text: en ? 'PRoot sandbox · Setup' : 'PRoot 沙盒 · 点此配置真 Root',
    icon: 'terminal',
    tone: 'warn',
  }
}

export function statusToolCardView(env, locale) {
  const en = isEnLocale(locale)
  const meta = stateMeta(env, locale)
  const children = [
    {
      type: 'callout',
      tone: meta.tone,
      text: en ? meta.bannerEn : meta.bannerZh,
    },
    {
      type: 'keyValue',
      items: [
        [en ? 'Mode' : '运行状态', en ? meta.labelEn : meta.labelZh],
        [en ? 'Module' : '模块版本', env.moduleVersion || (en ? 'Not installed' : '未安装')],
        ['Uid', env.uidLine],
        ['CapEff', env.capEff],
        ['android-sh', env.androidShReady ? (en ? 'Ready' : '可用') : (en ? 'Unavailable' : '不可用')],
      ],
    },
  ]
  if (env.state !== 'native-root') {
    children.push({
      type: 'steps',
      items: [
        {
          label: en ? 'Download module zip' : '下载模块 zip 并核对 SHA256SUMS.txt',
          status: 'current',
          detail: RELEASE_ZIP_URL,
        },
        {
          label: en ? 'Flash in Magisk / KSU / APatch & reboot' : '在 Magisk / KSU / APatch 刷入并重启手机',
          status: 'todo',
        },
        {
          label: en ? 'Connect SSH 127.0.0.1:2222 in DSH Go' : '在 DSH Go 添加 SSH 主机 127.0.0.1:2222',
          status: 'todo',
        },
      ],
    })
  }
  return {
    type: 'stack',
    title: en ? meta.labelEn : meta.labelZh,
    children,
  }
}

export function hostExecToolCardView(result) {
  const en = result.language === 'en'
  if (result.blocked) {
    return statusToolCardView(result.env, result.language)
  }
  return {
    type: 'stack',
    title: en ? `android-sh (exit ${result.exitCode})` : `宿主命令 (退出码 ${result.exitCode})`,
    children: [
      {
        type: 'callout',
        tone: result.exitCode === 0 ? 'good' : 'bad',
        text: result.summary,
      },
      {
        type: 'keyValue',
        items: [
          [en ? 'Exit code' : '退出码', String(result.exitCode)],
          [en ? 'Duration' : '耗时', `${result.durationMs} ms`],
        ],
      },
    ],
  }
}

export function panelView(env, locale) {
  const en = isEnLocale(locale)
  const meta = stateMeta(env, locale)
  const downloadDetail = env.mirrorUrl
    ? `${RELEASE_ZIP_URL} (${en ? 'mirror' : '镜像槽位'}: ${env.mirrorUrl})`
    : RELEASE_ZIP_URL

  return {
    type: 'stack',
    title: en ? 'Native Root' : '真 Root 环境',
    children: [
      {
        type: 'callout',
        tone: meta.tone,
        text: en ? meta.bannerEn : meta.bannerZh,
      },
      {
        type: 'keyValue',
        items: [
          [en ? 'Status' : '当前模式', en ? meta.labelEn : meta.labelZh],
          [en ? 'Module' : '模块版本', env.moduleVersion || (en ? 'Not detected' : '未检测到')],
          ['Uid', env.uidLine],
          ['CapEff', env.capEff],
          ['android-sh', env.androidShReady ? (en ? 'Available' : '就绪') : (en ? 'Missing' : '缺失')],
        ],
      },
      {
        type: 'steps',
        items: [
          {
            label: en ? '1. Download dsh-native-root-arm64.zip' : '1. 下载 dsh-native-root-arm64.zip',
            status: env.state === 'native-root' ? 'done' : 'current',
            detail: downloadDetail,
          },
          {
            label: en ? '2. Flash in Magisk / KernelSU / APatch & reboot' : '2. 在 Magisk / KSU / APatch 刷入并重启',
            status: env.state === 'native-root' ? 'done' : 'todo',
            detail: en
              ? 'Check SHA256SUMS.txt; boot exports config to /sdcard/Download/DSH-Root/'
              : '请核对 SHA256SUMS.txt；重启后自动导出参数到 Download/DSH-Root/',
          },
          {
            label: en ? '3. Add SSH host 127.0.0.1:2222 in DSH Go' : '3. DSH Go 添加 SSH 主机 127.0.0.1:2222',
            status: env.state === 'native-root' ? 'done' : 'todo',
            detail: en
              ? 'User: root, Key: dsh_root_id_ed25519, Cmd: /usr/local/bin/dsh web'
              : '用户名 root，导入 dsh_root_id_ed25519，启动命令 /usr/local/bin/dsh web',
          },
        ],
      },
      {
        type: 'text',
        tone: 'muted',
        text: en
          ? 'Note: android-sh executes in PID 1 mount namespace; Binder-based Android services stay subject to SELinux/namespace boundaries. Avoid modifying /system, /vendor, or /data/adb without caution.'
          : '提示：android-sh 在宿主机 PID 1 挂载命名空间执行，受 Binder 与 SELinux 边界约束；请勿随意修改 /system、/vendor 或 /data/adb。',
      },
      {
        type: 'actions',
        items: [
          { label: en ? 'Refresh' : '刷新自检', action: 'refresh', icon: 'refresh', style: 'primary' },
          { label: en ? 'Copy SSH' : '复制参数', action: 'copy-ssh', icon: 'copy' },
          { label: en ? 'Copy URL' : '复制直链', action: 'copy-url', icon: 'download' },
          { label: en ? 'Releases' : '下载页', action: 'open-release', icon: 'external' },
        ],
      },
    ],
  }
}

export function sshConfigText(locale) {
  const en = isEnLocale(locale)
  if (en) {
    return [
      'Host: 127.0.0.1',
      'Port: 2222',
      'Username: root',
      'Private key: /sdcard/Download/DSH-Root/dsh_root_id_ed25519',
      'Mode: Managed',
      'Launch command: /usr/local/bin/dsh web',
    ].join('\n')
  }
  return [
    '主机：127.0.0.1',
    '端口：2222',
    '用户名：root',
    '私钥：/sdcard/Download/DSH-Root/dsh_root_id_ed25519',
    '实例管理：托管启动',
    '启动命令：/usr/local/bin/dsh web',
  ].join('\n')
}
