import { accessSync, constants, readFileSync } from 'node:fs'

export const MIN_MODULE_VERSION = '1.0.0'
export const RELEASE_PAGE_URL = 'https://github.com/114514Qwe-hue/dsh-native-root/releases/latest'
export const RELEASE_ZIP_URL = 'https://github.com/114514Qwe-hue/dsh-native-root/releases/latest/download/dsh-native-root-arm64.zip'
export const RELEASE_SHA256_URL = 'https://github.com/114514Qwe-hue/dsh-native-root/releases/latest/download/SHA256SUMS.txt'

export function parseProcStatus(text) {
  let uidLine = ''
  let capEff = ''
  for (const raw of String(text || '').split(/\r?\n/)) {
    if (raw.startsWith('Uid:')) {
      uidLine = raw.slice(4).trim()
    } else if (raw.startsWith('CapEff:')) {
      capEff = raw.slice(7).trim()
    }
  }
  const uidParts = uidLine.split(/\s+/).filter(Boolean)
  const uidAllZero = uidParts.length >= 4 && uidParts.every((x) => x === '0')
  const capNonZero = /^[0-9a-fA-F]+$/.test(capEff) && /[1-9a-fA-F]/.test(capEff)
  return { uidLine, capEff, uidAllZero, capNonZero }
}

export function compareSemver(a, b) {
  const pa = String(a || '').trim().split('.').map((n) => Number.parseInt(n, 10) || 0)
  const pb = String(b || '').trim().split('.').map((n) => Number.parseInt(n, 10) || 0)
  for (let i = 0; i < 3; i++) {
    const da = pa[i] ?? 0
    const db = pb[i] ?? 0
    if (da > db) return 1
    if (da < db) return -1
  }
  return 0
}

export function probeEnvironment(options = {}) {
  const statusPath = options.statusPath ?? process.env.DSH_NATIVE_ROOT_STATUS_PATH ?? '/proc/self/status'
  const versionPath = options.versionPath ?? process.env.DSH_NATIVE_ROOT_VERSION_PATH ?? '/etc/dsh-native-root.version'
  const androidShPath = options.androidShPath ?? process.env.DSH_NATIVE_ROOT_ANDROID_SH ?? '/usr/local/bin/android-sh'
  const mirrorUrl = options.mirrorUrl ?? process.env.DSH_NATIVE_ROOT_MIRROR_URL ?? ''

  let status = { uidLine: '', capEff: '', uidAllZero: false, capNonZero: false }
  try {
    status = parseProcStatus(readFileSync(statusPath, 'utf8'))
  } catch {
    // Non-Linux or restricted procfs
  }

  let moduleVersion = ''
  try {
    moduleVersion = readFileSync(versionPath, 'utf8').trim().split(/\r?\n/)[0]?.trim() || ''
  } catch {
    moduleVersion = ''
  }

  let androidShReady = false
  try {
    accessSync(androidShPath, constants.X_OK)
    androidShReady = true
  } catch {
    androidShReady = false
  }

  let state = 'proot-sandbox'
  if (status.uidAllZero && status.capNonZero) {
    if (moduleVersion && compareSemver(moduleVersion, MIN_MODULE_VERSION) >= 0 && androidShReady) {
      state = 'native-root'
    } else if (moduleVersion || androidShReady) {
      state = 'upgrade-needed'
    } else {
      // Running as real root on another host/chroot without this module installed
      state = 'upgrade-needed'
    }
  }

  return {
    state,
    moduleVersion: moduleVersion || null,
    uidLine: status.uidLine || 'unavailable',
    capEff: status.capEff || 'unavailable',
    androidShReady,
    androidShPath,
    mirrorUrl,
    releasePageUrl: RELEASE_PAGE_URL,
    releaseZipUrl: RELEASE_ZIP_URL,
    releaseSha256Url: RELEASE_SHA256_URL,
  }
}
