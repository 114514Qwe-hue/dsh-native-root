import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { defineTool } from '@deepseek-ai/dsh-tools'
import { probeEnvironment, RELEASE_PAGE_URL, RELEASE_SHA256_URL, RELEASE_ZIP_URL } from './env.js'
import { hostExecToolCardView, isEnLocale, panelView, sshConfigText, statusToolCardView, stripData, toolCard } from './view.js'

const execFileAsync = promisify(execFile)

export const name = 'dsh-native-root'
export const inject = ['tools']

function truncateText(text, max = 6000) {
  const str = String(text || '')
  return str.length <= max ? str : `${str.slice(0, max)}\n...[truncated ${str.length - max} chars]`
}

export function apply(ctx) {
  ctx.tools.register(defineTool({
    name: 'native_root_status',
    host: 'independent',
    description:
      'Inspect whether DSH is running inside the true-root Ubuntu chroot (with /usr/local/bin/android-sh) ' +
      'or still in the non-root PRoot sandbox, and return the 3-step module installation guide if needed.',
    parameters: {
      language: { type: 'string', enum: ['zh', 'en'], description: 'Output language, default zh.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        properties: {
          state: { type: 'string', enum: ['native-root', 'upgrade-needed', 'proot-sandbox'], required: true },
          moduleVersion: { oneOf: [{ type: 'string' }, { type: 'null' }], required: true },
          uidLine: { type: 'string', required: true },
          capEff: { type: 'string', required: true },
          androidShReady: { type: 'boolean', required: true },
          language: { type: 'string', enum: ['zh', 'en'], required: true },
        },
      },
      render: (_args, value) => [{
        type: 'text',
        text: JSON.stringify({
          ...value,
          releaseZipUrl: RELEASE_ZIP_URL,
          sha256Url: RELEASE_SHA256_URL,
        }, null, 2),
      }],
      presentationMeta: toolCard((_args, value) => statusToolCardView(value, value.language)),
    },
    isConcurrencySafe: () => true,
    execute: (args) => {
      const env = probeEnvironment()
      return {
        state: env.state,
        moduleVersion: env.moduleVersion,
        uidLine: env.uidLine,
        capEff: env.capEff,
        androidShReady: env.androidShReady,
        language: args.language === 'en' ? 'en' : 'zh',
      }
    },
  }))

  ctx.tools.register(defineTool({
    name: 'android_host_exec',
    host: 'independent',
    description:
      'Execute an Android host shell command from inside the dsh-native-root chroot via /usr/local/bin/android-sh ' +
      '(enters PID 1 mount namespace). Requires true-root environment; returns installation guide in PRoot. ' +
      'Note Binder/SELinux limits apply and high-risk system paths (/system, /vendor, /data/adb) must be handled cautiously.',
    parameters: {
      command: { type: 'string', required: true, description: 'Android shell command passed to /usr/local/bin/android-sh.' },
      timeoutMs: { type: 'integer', description: 'Timeout in ms (1000-30000). Default 10000.' },
      language: { type: 'string', enum: ['zh', 'en'], description: 'Output language, default zh.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        properties: {
          blocked: { type: 'boolean', required: true },
          exitCode: { type: 'integer', required: true },
          durationMs: { type: 'integer', required: true },
          summary: { type: 'string', required: true },
          stdout: { type: 'string', required: true },
          stderr: { type: 'string', required: true },
          language: { type: 'string', enum: ['zh', 'en'], required: true },
          env: { type: 'object', required: true },
        },
      },
      render: (_args, value) => {
        if (value.blocked) {
          return [{
            type: 'text',
            text: value.language === 'en'
              ? `True-root chroot is not active (${value.env.state}). Install ${RELEASE_ZIP_URL} (verify ${RELEASE_SHA256_URL}) and connect via SSH 127.0.0.1:2222.`
              : `当前未处于真 Root 环境（${value.env.state}），无法调用 /usr/local/bin/android-sh。\n请先刷入模块 ${RELEASE_ZIP_URL}（核对 ${RELEASE_SHA256_URL}）并在 DSH Go 中添加 127.0.0.1:2222 SSH 主机。`,
          }]
        }
        return [{
          type: 'text',
          text: [
            `exit=${value.exitCode} (${value.durationMs}ms)`,
            value.stdout ? `stdout:\n${value.stdout}` : '',
            value.stderr ? `stderr:\n${value.stderr}` : '',
          ].filter(Boolean).join('\n'),
        }]
      },
      presentationMeta: toolCard((_args, value) => hostExecToolCardView(value)),
    },
    isConcurrencySafe: () => false,
    execute: async (args, exec) => {
      const language = args.language === 'en' ? 'en' : 'zh'
      const env = probeEnvironment()
      if (env.state !== 'native-root' || !env.androidShReady) {
        return {
          blocked: true,
          exitCode: 126,
          durationMs: 0,
          summary: language === 'en' ? 'Requires native-root chroot' : '当前不在真 Root 容器内，请先刷入模块',
          stdout: '',
          stderr: '',
          language,
          env,
        }
      }
      const timeout = Math.max(1000, Math.min(30000, Number(args.timeoutMs) || 10000))
      const started = Date.now()
      try {
        const { stdout, stderr } = await execFileAsync(env.androidShPath, [String(args.command)], {
          timeout,
          maxBuffer: 256 * 1024,
          signal: exec?.signal,
        })
        return {
          blocked: false,
          exitCode: 0,
          durationMs: Date.now() - started,
          summary: language === 'en' ? 'Command completed' : '宿主命令执行完成',
          stdout: truncateText(stdout),
          stderr: truncateText(stderr),
          language,
          env,
        }
      } catch (err) {
        const code = Number.isInteger(err?.code) ? err.code : 1
        return {
          blocked: false,
          exitCode: code,
          durationMs: Date.now() - started,
          summary: language === 'en' ? `Command failed (exit ${code})` : `宿主命令退出码 ${code}`,
          stdout: truncateText(err?.stdout || ''),
          stderr: truncateText(err?.stderr || err?.message || ''),
          language,
          env,
        }
      }
    },
  }))

  ctx.inject(['dshGo'], (ctx) => {
    ctx.dshGo.strip('root-strip', (_scope, emit, caps) => {
      emit(stripData(probeEnvironment(), caps?.locale))
      return () => {}
    })

    ctx.dshGo.panel('root-panel', {
      view: (_scope, caps) => panelView(probeEnvironment(), caps?.locale),
      actions: {
        refresh: (_scope, event) => [
          { type: 'refresh', id: 'root-panel' },
          { type: 'toast', text: isEnLocale(event?.locale) ? 'Status refreshed' : '已刷新自检状态' },
        ],
        'copy-ssh': (_scope, event) => [
          { type: 'copy', text: sshConfigText(event?.locale) },
          { type: 'toast', text: isEnLocale(event?.locale) ? 'SSH params copied' : '已复制 SSH 连接参数' },
        ],
        'copy-url': (_scope, event) => [
          { type: 'copy', text: RELEASE_ZIP_URL },
          { type: 'toast', text: isEnLocale(event?.locale) ? 'Download URL copied' : '已复制模块直链' },
        ],
        'open-release': () => ({ type: 'link', url: RELEASE_PAGE_URL }),
      },
    })
  })
}
