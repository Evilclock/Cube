#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory}"

/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p node --input-type=module - <<'NODE'
import { createRequire } from 'node:module'
import { existsSync, mkdirSync, rmSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { performance } from 'node:perf_hooks'

const mark = (label, start) => console.log(`${label}: ${(performance.now() - start).toFixed(0)}ms`)
const fail = (message, code = 1) => { const error = new Error(message); error.exitCode = code; throw error }
const rawUrl = process.env.CAPTURE_URL
const output = resolve(process.env.CAPTURE_DIR)
let url
try { url = new URL(rawUrl) } catch { fail('CAPTURE_URL must be a valid absolute URL.') }
if (!['http:', 'https:'].includes(url.protocol)) fail('CAPTURE_URL must use HTTP or HTTPS.')

const runtime = join(process.env.HOME || '', '.local/share/omgithub-playwright')
let chromium, config
try {
  const require = createRequire(join(runtime, 'package.json'))
  ;({ chromium } = require('playwright'))
  const configPath = join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json')
  if (!existsSync(configPath)) fail(`Browser configuration is missing: ${configPath}`, 75)
  const fs = await import('node:fs/promises')
  config = JSON.parse(await fs.readFile(configPath, 'utf8'))
  if (process.platform === 'linux') {
    const displayFile = join(runtime, 'display')
    if (!process.env.DISPLAY && existsSync(displayFile)) process.env.DISPLAY = ':' + (await fs.readFile(displayFile, 'utf8')).trim()
  }
} catch (error) {
  if (error.exitCode) throw error
  fail(`Browser tooling is unavailable: ${error.message}`, 75)
}

mkdirSync(output, { recursive: true })
for (const name of ['final-desktop.png', 'final-mobile.png']) rmSync(join(output, name), { force: true })
let browser
let exitCode = 0
try {
  const launchStart = performance.now()
  try { browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }) }
  catch (error) { fail(`Could not launch capture browser: ${error.message}`, 75) }
  mark('Browser launch', launchStart)

  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    const stepStart = performance.now()
    let page
    try {
      page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: name === 'mobile' ? 2 : 1 })
      page.setDefaultTimeout(20000)
      const pageErrors = []
      page.on('pageerror', error => pageErrors.push(error.message))
      let response
      const navigationStart = performance.now()
      try { response = await page.goto(rawUrl, { waitUntil: 'domcontentloaded', timeout: 45000 }) }
      catch (error) { fail(`Temporary navigation failure for ${rawUrl}: ${error.message}`, 75) }
      mark(`${name} navigation`, navigationStart)
      if (!response) fail(`No HTTP response while loading ${rawUrl}.`, 75)
      if (!response.ok()) {
        const status = response.status()
        fail(`Preview returned HTTP ${status} for ${rawUrl}.`, status === 408 || status === 429 || status >= 500 ? 75 : 1)
      }

      const renderStart = performance.now()
      try {
        await page.locator('#newGame').waitFor({ state: 'visible', timeout: 20000 })
        await page.waitForFunction(() => {
          const button = document.querySelector('#newGame')
          const rect = button?.getBoundingClientRect()
          return document.visibilityState === 'visible' && document.title.includes('THE CUBE') && rect && rect.width > 0 && rect.height > 0
        }, null, { timeout: 10000 })
      } catch (error) {
        fail(`Application did not render its visible main menu at ${width}x${height}: ${error.message}`)
      }
      if (pageErrors.length) fail(`Application JavaScript error: ${pageErrors.join('; ')}`)
      mark(`${name} rendered-content wait`, renderStart)

      // Fonts are optional (the page includes local system fallbacks); don't let a
      // third-party font service delay otherwise complete preview evidence.
      await page.evaluate(() => Promise.race([document.fonts.ready, new Promise(resolve => setTimeout(resolve, 2500))]))
      const shotStart = performance.now()
      await page.screenshot({ path: join(output, `final-${name}.png`), timeout: 30000 })
      mark(`${name} screenshot`, shotStart)
      await page.close()
      mark(`${name} total`, stepStart)
    } catch (error) {
      if (page) await page.close().catch(() => {})
      throw error
    }
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  if (browser) {
    const closeStart = performance.now()
    try { await browser.close(); mark('Browser close', closeStart) }
    catch (error) { console.error(`Could not close capture browser: ${error.message}`); exitCode ||= 75 }
  }
}
process.exitCode = exitCode
NODE
