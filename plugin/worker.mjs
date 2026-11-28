// The Orca plugin's worker. Orca's plugin directory takes no binaries, so the plugin ships the Swift source and
// this compiles it on the Mac it is installed on (build.sh, the same script a manual install runs), installs
// the app in ~/Applications and opens it. After that the app looks after itself: this only says "the plugin is
// on" in plugin.json, and the app quits when that stops being true (Sources/Plugin.swift).
//
// It runs for as long as the plugin is enabled, because the manifest has a status bar item. The item is
// only shown while there is something to say: building, or what went wrong.
import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ITEM = 'touch-bar'
const home = homedir()
const appPath = join(home, 'Applications', 'Orca Touch Bar.app')
const statePath = join(home, '.config', 'orca-touch-bar', 'plugin.json')
const buildDir = join(home, 'Library', 'Caches', 'orca-touch-bar')
const appLog = join(home, 'Library', 'Logs', 'OrcaTouchBar.log')
const pluginDir = resolve(dirname(fileURLToPath(import.meta.url)), '..')

// The app must not inherit anything from Orca's worker: Orca stops every process that carries one of its
// sessions' variables, and build.sh reads only these.
const cleanEnv = { HOME: home, PATH: '/usr/bin:/bin:/usr/sbin:/sbin', OTB_PLUGIN: '1', OTB_BUILD_DIR: buildDir }

/** @returns {Promise<{ code: number, out: string, err: string }>} */
function run(cmd, args, timeoutMs = 20_000) {
  return new Promise((done) =>
    execFile(cmd, args, { env: cleanEnv, timeout: timeoutMs, maxBuffer: 8 * 1024 * 1024 }, (error, out, err) =>
      done({ code: !error ? 0 : typeof error.code === 'number' ? error.code : 1, out: String(out ?? ''), err: String(err ?? '') })
    )
  )
}

function readState() {
  try {
    return JSON.parse(readFileSync(statePath, 'utf8'))
  } catch {
    return {}
  }
}

function writeState(patch) {
  mkdirSync(dirname(statePath), { recursive: true })
  const tmp = `${statePath}.${process.pid}.tmp`
  writeFileSync(tmp, JSON.stringify({ ...readState(), pluginDir, ...patch }, null, 2) + '\n')
  renameSync(tmp, statePath)
}

/** Changes when anything that goes into the app does, so an update of the plugin rebuilds it only then. */
function sourceHash() {
  const hash = createHash('sha256')
  const sources = join(pluginDir, 'Sources')
  for (const name of readdirSync(sources).filter((n) => n.endsWith('.swift')).sort()) {
    hash.update(name).update(readFileSync(join(sources, name)))
  }
  hash.update(readFileSync(join(pluginDir, 'build.sh')))
  return hash.digest('hex').slice(0, 16)
}

const appInstalled = () => existsSync(join(appPath, 'Contents', 'MacOS', 'OrcaTouchBar'))
const appRunning = async () => (await run('/usr/bin/pgrep', ['-xq', 'OrcaTouchBar'])).code === 0

/** What the app said about the Accessibility permission the last time it started. */
function accessibility() {
  try {
    const starts = readFileSync(appLog, 'utf8').split('\n').filter((line) => line.includes('accessibility='))
    return starts.at(-1)?.includes('accessibility=true') ?? null
  } catch {
    return null
  }
}

/** @param {import('orca/worker').OrcaWorkerApi} orca */
export default function activate(orca) {
  let hideTimer
  const show = (fields) => {
    clearTimeout(hideTimer)
    return orca.host.call('statusBar.update', { id: ITEM, visible: true, ...fields }).catch((e) => orca.log(`statusBar.update: ${e}`))
  }
  const hide = () => orca.host.call('statusBar.update', { id: ITEM, visible: false }).catch(() => undefined)

  if (process.platform !== 'darwin') {
    orca.log('not macOS: there is no Touch Bar here, nothing to do')
    void hide()
    for (const id of ['touchBar.status', 'touchBar.rebuild', 'touchBar.signingIdentity']) {
      orca.commands.register(id, () => 'Touch Bar for Orca only does something on a MacBook Pro with a Touch Bar.')
    }
    return
  }

  let busy = null

  /** Builds and installs the app when it is missing or older than this plugin, and makes sure it runs. */
  async function ensure(force) {
    writeState({ workerPid: process.pid })
    const hash = sourceHash()
    if (!force && appInstalled() && readState().sourceHash === hash) {
      if (!(await appRunning())) await run('/usr/bin/open', [appPath])
      void hide()
      return 'Touch Bar for Orca is on.'
    }
    // `xcode-select -p` only asks; `xcrun` on a Mac without the tools opens Apple's install dialog.
    if ((await run('/usr/bin/xcode-select', ['-p'])).code !== 0) {
      const how = 'It needs the Xcode Command Line Tools to build the app: run `xcode-select --install` in a terminal, then “Touch Bar: Rebuild and restart”.'
      void show({ text: 'Touch Bar: needs Xcode tools', icon: 'warning', tone: 'warning', tooltip: how })
      return how
    }
    void show({ text: 'Touch Bar: building…', icon: 'hammer', tone: 'neutral', tooltip: 'Compiling the Touch Bar app on this Mac. It takes under a minute, the first time and after an update.' })
    const started = Date.now()
    const built = await run('/bin/bash', [join(pluginDir, 'build.sh'), '--install'], 10 * 60_000)
    if (built.code !== 0) {
      const lines = (built.err + '\n' + built.out).split('\n').filter((line) => line.trim())
      const why = (lines.filter((line) => line.includes('error')).slice(0, 3).join(' | ') || lines.slice(-2).join(' | ')).slice(0, 400)
      orca.log(`build failed (${built.code}): ${lines.slice(-12).join('\n')}`)
      void show({ text: 'Touch Bar: build failed', icon: 'error', tone: 'danger', tooltip: why || 'See the plugin logs.' })
      return `The Touch Bar app did not build: ${why}`
    }
    writeState({ workerPid: process.pid, sourceHash: hash })
    orca.log(`built and installed in ${Math.round((Date.now() - started) / 1000)} s: ${built.out.trim().split('\n').join(' · ')}`)
    void show({ text: 'Touch Bar ready', icon: 'check', tone: 'success', tooltip: 'The Touch Bar shows Orca whenever Orca is the active app.' })
    hideTimer = setTimeout(hide, 8000)
    return 'Touch Bar for Orca is built and on.'
  }

  /** One build at a time: a command pressed while it builds waits for the same build. */
  const once = (force) => (busy ??= ensure(force).catch((e) => { orca.log(`ensure: ${e?.stack ?? e}`); return `Touch Bar for Orca failed: ${e}` }).finally(() => { busy = null }))

  orca.commands.register('touchBar.rebuild', () => once(true))

  orca.commands.register('touchBar.status', async () => {
    if (busy) return 'Touch Bar for Orca is building the app.'
    const state = (await once(false)).replace(/\.$/, '')
    const signed = (await run('/usr/bin/codesign', ['-dv', '--verbose=2', appPath])).err
    const identity = /Authority=(.+)/.exec(signed)?.[1] ?? (signed.includes('adhoc') ? 'ad-hoc' : 'unknown')
    const granted = accessibility()
    return [
      state,
      `Signed: ${identity}${identity === 'ad-hoc' ? ' (macOS asks for the Accessibility permission again after each update; “Touch Bar: Create a signing identity” avoids that)' : ''}`,
      `Accessibility permission: ${granted === null ? 'unknown' : granted ? 'granted' : 'not granted yet (the first tap on dictation or search asks for it)'}`,
      'Settings are in the app’s menu bar icon.'
    ].join('. ')
  })

  orca.commands.register('touchBar.signingIdentity', async () => {
    const made = await run('/bin/bash', [join(pluginDir, 'make-signing-cert.sh')], 60_000)
    if (made.code !== 0) {
      orca.log(`make-signing-cert.sh failed (${made.code}): ${made.err.slice(-600)}`)
      return `Could not create the signing identity: ${made.err.trim().split('\n').at(-1) ?? 'see the plugin logs'}`
    }
    return `${made.out.trim().split('\n').at(-1)}. ${await once(true)} macOS will ask for the Accessibility permission one more time.`
  })

  void once(false)
}

/** The plugin was switched off, or Orca is quitting: the app reads this and quits. */
export function deactivate() {
  if (process.platform !== 'darwin') return
  try {
    writeState({ workerPid: 0 })
  } catch {
    /* the app also notices that this process is gone */
  }
}
