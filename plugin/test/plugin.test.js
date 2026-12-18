import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, rmSync, writeFileSync, chmodSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { parseProcStatus, probeEnvironment } from '../lib/env.js'
import { panelView, statusToolCardView, stripData } from '../lib/view.js'

test('parseProcStatus detects true root vs proot zero CapEff', () => {
  const realRoot = parseProcStatus('Name:\tnode\nUid:\t0\t0\t0\t0\nCapEff:\t000001ffffffffff\n')
  assert.equal(realRoot.uidAllZero, true)
  assert.equal(realRoot.capNonZero, true)

  const proot = parseProcStatus('Name:\tnode\nUid:\t0\t0\t0\t0\nCapEff:\t0000000000000000\n')
  assert.equal(proot.uidAllZero, true)
  assert.equal(proot.capNonZero, false)
})

test('probeEnvironment distinguishes native-root, upgrade-needed, and proot-sandbox', () => {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-native-root-test-'))
  try {
    const st = join(dir, 'status')
    const ver = join(dir, 'version')
    const ash = join(dir, 'android-sh')

    writeFileSync(st, 'Uid:\t0\t0\t0\t0\nCapEff:\t0000000000000000\n')
    assert.equal(probeEnvironment({ statusPath: st, versionPath: ver, androidShPath: ash }).state, 'proot-sandbox')

    writeFileSync(st, 'Uid:\t0\t0\t0\t0\nCapEff:\t000001ffffffffff\n')
    writeFileSync(ver, '0.9.0\n')
    assert.equal(probeEnvironment({ statusPath: st, versionPath: ver, androidShPath: ash }).state, 'upgrade-needed')

    writeFileSync(ver, '1.0.0\n')
    writeFileSync(ash, '#!/bin/sh\necho ok\n')
    if (process.platform !== 'win32') chmodSync(ash, 0o755)
    const active = probeEnvironment({ statusPath: st, versionPath: ver, androidShPath: ash })
    assert.equal(active.state, 'native-root')
    assert.equal(active.moduleVersion, '1.0.0')
    assert.equal(active.androidShReady, true)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('views serialize cleanly within limits', () => {
  const env = { state: 'proot-sandbox', moduleVersion: null, uidLine: '0 0 0 0', capEff: '0000000000000000', androidShReady: false, mirrorUrl: '' }
  const card = statusToolCardView(env, 'zh')
  const panel = panelView(env, 'zh')
  const strip = stripData(env, 'zh')
  assert.ok(Buffer.byteLength(JSON.stringify(card)) <= 8192)
  assert.ok(Buffer.byteLength(JSON.stringify(panel)) <= 32768)
  assert.ok(strip.text.length <= 24)
})
