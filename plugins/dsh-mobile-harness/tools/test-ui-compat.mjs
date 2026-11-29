#!/usr/bin/env node
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import { test } from 'node:test'
import { hasNativeMobileLayout, readHostRelease } from '../lib/ui-compat.js'
import { injectViewport, selectGatewayUiMode } from '../lib/proxy.js'
import { injectPwa } from '../lib/pwa.js'

const source = readFileSync(new URL('../lib/client.mobile-skin.js', import.meta.url), 'utf8')
const htmlFor = (version) => `<!doctype html><html><head><script>globalThis["__DSH_BOOT__"] = ${JSON.stringify({ release: { version } })}</script><meta name="viewport" content="width=device-width, initial-scale=1"></head><body></body></html>`

function skinFixture(version, { mode = 'tablet', canvas = false } = {}) {
  let factory
  let probe
  let nativeDrawer = false
  let writes = 0
  let observing = false
  const mediaListeners = new Set()
  const frame = { querySelector: () => ({}) }
  const context = {
    __ModuleLoader__: { load: (registration) => { factory = registration.factory } },
    __DSH_BOOT__: version ? { release: { version } } : {},
    MutationObserver: class {
      constructor(callback) { probe = callback }
      observe() { observing = true }
      disconnect() { observing = false }
    },
    document: {
      body: {},
      documentElement: { getAttribute: () => mode },
      querySelector: (selector) => selector === '[data-sidebar-drawer]'
        ? nativeDrawer ? frame : null
        : selector === 'meta[name="viewport"]' ? { getAttribute: () => canvas ? 'width=1280' : 'width=device-width' } : null,
      createElement() { writes += 1; throw new Error('native host must not install legacy DOM') }
    },
    window: {
      matchMedia: () => ({ matches: true, addEventListener: (_, fn) => mediaListeners.add(fn), removeEventListener: (_, fn) => mediaListeners.delete(fn) })
    }
  }
  runInNewContext(source, context)
  const api = factory()
  return {
    context, api,
    get writes() { return writes },
    get observing() { return observing },
    get mediaListeners() { return mediaListeners.size },
    showDrawer() { nativeDrawer = true; probe?.() },
    hideDrawer() { nativeDrawer = false; context.__dshMobileSkin.refresh() }
  }
}

test('native UI version threshold compares numeric components and prereleases', () => {
  for (const version of ['0.2.1-rc.5', '0.2.2-beta.9', '0.2.2-rc.0', undefined, 'local-build']) assert.equal(hasNativeMobileLayout(version), false, String(version))
  for (const version of ['0.2.2-rc.1', '0.2.2-rc.10', '0.2.2', '0.2.2+build.1', '0.2.3', '0.10.0', '1.0.0']) assert.equal(hasNativeMobileLayout(version), true, version)
})

test('client generation selection agrees with gateway version selection', () => {
  for (const version of ['0.2.1-rc.5', '0.2.2-beta.9', '0.2.2-rc.0', '0.2.2-rc.1', '0.2.2-rc.10', '0.2.2', '0.2.2+build.1', '0.2.3', '0.10.0', '1.0.0', 'local-build']) {
    const f = skinFixture(version, { mode: 'compat', canvas: true })
    const dispose = f.api.installMobileSkin('body{}')
    assert.equal(f.context.__dshMobileSkin.getState().compatibility === 'native', hasNativeMobileLayout(version), version)
    dispose()
  }
})

test('native host skips skin, navigation fold, viewport writes, and event interception', () => {
  for (const version of ['0.2.2-rc.1', '0.2.2', '0.10.0']) {
    for (const mode of ['phone', 'tablet', null, 'compat']) {
      const f = skinFixture(version, { mode, canvas: mode === 'compat' })
      const dispose = f.api.installMobileSkin('body{}')
      const state = f.context.__dshMobileSkin.getState()
      assert.equal(state.active, false)
      assert.equal(state.compatibility, 'native')
      assert.equal(state.layout, mode === 'compat' ? 'compat' : 'native')
      assert.equal(state.hostVersion, version)
      assert.equal(f.writes, 0)
      assert.equal(f.observing, false)
      dispose()
      assert.equal(f.mediaListeners, 0)
      assert.equal(f.context.__dshMobileSkin, undefined)
    }
  }
})

test('unversioned native drawer is detected after mount and remains native on widening', () => {
  const f = skinFixture(undefined, { mode: 'compat', canvas: true })
  const dispose = f.api.installMobileSkin('body{}')
  assert.equal(f.observing, true)
  f.showDrawer()
  assert.equal(f.context.__dshMobileSkin.getState().compatibility, 'native')
  assert.equal(f.observing, false)
  f.hideDrawer()
  assert.equal(f.context.__dshMobileSkin.getState().compatibility, 'native')
  assert.equal(f.writes, 0)
  dispose()
})

test('legacy host retains compat-canvas opt out and inactive diagnostics', () => {
  const f = skinFixture('0.2.1-rc.5', { mode: 'compat', canvas: true })
  const dispose = f.api.installMobileSkin('body{}')
  assert.equal(f.context.__dshMobileSkin.getState().active, false)
  assert.equal(f.context.__dshMobileSkin.getState().compatibility, 'inactive')
  assert.equal(f.writes, 0)
  dispose()
})

test('gateway reads JSON release metadata without executing script text', () => {
  assert.equal(readHostRelease(htmlFor('0.2.2-rc.1')), '0.2.2-rc.1')
  assert.equal(readHostRelease('<script>window.__DSH_BOOT__={"release":{"version":"0.2.2"}};</script>'), '0.2.2')
  assert.equal(readHostRelease('<script>globalThis["__DSH_BOOT__"] = (()=>{throw Error()})()</script>'), undefined)
})

test('gateway preserves native viewport while legacy skin keeps resizes-content', () => {
  const native = injectViewport(htmlFor('0.2.2-rc.1'), 'tablet')
  assert.match(native, /data-dru-ui="tablet"/)
  assert.match(native, /content="width=device-width, initial-scale=1"/)
  assert.doesNotMatch(native, /interactive-widget/)
  assert.match(injectViewport(htmlFor('0.2.1-rc.5'), 'phone'), /interactive-widget=resizes-content/)
  assert.match(injectViewport(htmlFor('0.2.2-rc.1'), 'compat'), /width=1280/)
})

test('desktop-class iPad UA preserves the viewport in auto and respects per-device modes', () => {
  const ua = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15'
  const html = htmlFor('0.2.2-rc.5')
  assert.equal(injectViewport(html, selectGatewayUiMode(undefined, 'auto', ua)), html)
  assert.equal(injectViewport(html, selectGatewayUiMode(undefined, 'compat', ua)), html)
  const tablet = injectViewport(html, selectGatewayUiMode('tablet', 'compat', ua))
  assert.match(tablet, /data-dru-ui="tablet"/)
  assert.match(tablet, /width=device-width/)
  const compat = injectViewport(html, selectGatewayUiMode('compat', 'auto', ua))
  assert.match(compat, /data-dru-ui="compat"/)
  assert.match(compat, /width=1280/)
  assert.equal(selectGatewayUiMode(undefined, 'auto', `${ua} Mobile/15E148`), 'tablet')
})

test('native PWA metadata is replaced once while boot release remains readable', () => {
  const html = htmlFor('0.2.2-rc.1').replace('</head>', '<link rel="manifest" href="/manifest.webmanifest"><link rel="apple-touch-icon" href="/apple-touch-icon.png"></head>')
  const remote = injectPwa(injectViewport(html, 'phone'))
  assert.equal((remote.match(/rel="manifest"/g) ?? []).length, 1)
  assert.match(remote, /href="\/__pwa\/manifest.webmanifest"/)
  assert.equal(readHostRelease(remote), '0.2.2-rc.1')
})

test('only the vertical native iOS shell replaces the collapsed left grid track', () => {
  const html = injectPwa(htmlFor('0.2.2-rc.5'))
  const rules = html.split('\n').filter((line) => line.includes('grid-template-columns:0px minmax(0,1fr)'))
  const scope = 'html[data-dsh-ios-native-shell="1"][data-dsh-native-bar="vertical"]:not([data-dru-ui="compat"]) [class*="_frame"][data-sidebar-collapsed]'
  assert.deepEqual(rules, [
    `${scope}:is([data-rightbar-collapsed],[data-rightbar-fullscreen]){grid-template-columns:0px minmax(0,1fr) 0px!important}`,
    `${scope}:not([data-rightbar-collapsed]):not([data-rightbar-fullscreen]){grid-template-columns:0px minmax(0,1fr) max-content!important}`
  ])
})

const iosNativeScope = 'html[data-dsh-ios-native-shell="1"]:not([data-dru-ui="compat"])'

test('native iOS keyboard clearance applies only to the outer app frame', () => {
  const html = injectPwa(htmlFor('0.2.2-rc.5'))
  const clearanceSelectors = [...html.matchAll(/^([^\n{]+)\{[^}]*padding-bottom:\s*var\(--dsh-ios-kb,/gm)].map(([, selector]) => selector)
  assert.deepEqual(clearanceSelectors, [`${iosNativeScope} [class*="_frame"]:has(> [class*="_centerCol"])`])
})

test('native iOS conversation width overrides are present in the head and agree with the client skin', () => {
  const html = injectPwa(htmlFor('0.2.2-rc.5'))
  const headCss = html.match(/<style id="dsh-pwa-safe-area">([\s\S]*?)<\/style>/)?.[1] ?? ''
  const clientCss = readFileSync(new URL('../lib/client.mobile-styles.js', import.meta.url), 'utf8')
  const declarations = (css, suffix) => {
    const selector = iosNativeScope + suffix
    const line = css.split('\n').find((line) => [selector + '{', selector + ' {'].some((prefix) => line.startsWith(prefix)))
    const block = line && css.slice(css.indexOf(line)).split('{')[1].split('}')[0]
    return (block ?? '').replace(/\s+/g, '').split(';').filter(Boolean)
  }
  for (const [suffix, expected] of [
    ['', '--dsh-ios-content-gutter:16px'],
    [' [data-conversation-content]', '--dsh-chat-content-width:100%!important'],
    [' [data-conversation-content]', '--dsh-composer-card-max-width:100%!important'],
    [' [data-conversation-scroll]', 'padding-inline:var(--dsh-ios-content-gutter)!important'],
    [' [data-conversation-scroll] [class$="_scroll"]:has(> [data-chat-flow])', 'padding-inline:0!important'],
    [' [data-chat-flow] [class$="_userStack"]', 'max-width:85%!important'],
    [' [data-composer-seat] [data-testid="todo-panel"]', '--dsh-composer-dock-inset:0px!important']
  ]) {
    const head = declarations(headCss, suffix)
    assert.ok(head.includes(expected), `${suffix}: ${expected}`)
    assert.deepEqual(declarations(clientCss, suffix), head, suffix)
  }
})

test('native side-rail auto matrix follows Apple HIG across iPhone Duo poses and respects preference', () => {
  let factory
  const attrs = new Map()
  const styleWrites = new Map()
  const storage = new Map()
  const headNodes = []
  let size = { w: 466, h: 678 }
  let coarse = true
  let saEdge = 'right'
  let saTop = 0
  let iosHomeScreen = true
  const root = {
    get clientWidth() { return size.w },
    style: { getPropertyValue: () => '', setProperty: (k, v) => styleWrites.set(k, v) },
    getAttribute: (k) => attrs.get(k) ?? null,
    setAttribute: (k, v) => attrs.set(k, String(v)),
    removeAttribute: (k) => attrs.delete(k)
  }
  const listeners = new Map()
  const context = {
    __ModuleLoader__: { load: (reg) => { factory = reg.factory } },
    __DSH_BOOT__: { release: { version: '0.2.2-rc.5' } },
    __dshPwa: { getState: () => ({ sideBarEdge: saEdge, iosHomeScreen, safeArea: { top: saTop, right: saEdge === 'right' ? 84 : 0, bottom: 34, left: saEdge === 'left' ? 84 : 0 } }) },
    Event: class {},
    document: {
      body: {},
      head: { appendChild: (el) => headNodes.push(el) },
      documentElement: root,
      querySelector: (sel) => sel === 'meta[name="viewport"]' ? { getAttribute: () => 'width=device-width, initial-scale=1' } : null,
      createElement: () => ({ id: '', textContent: '', remove() {} }),
      addEventListener() {},
      removeEventListener() {}
    },
    window: {
      get innerWidth() { return size.w },
      get innerHeight() { return size.h },
      localStorage: { getItem: (k) => storage.get(k) ?? null, setItem: (k, v) => storage.set(k, v) },
      matchMedia: (q) => ({ matches: q.includes('coarse') ? coarse : false, addEventListener() {}, removeEventListener() {} }),
      addEventListener: (k, fn) => listeners.set(k, fn),
      removeEventListener: (k) => listeners.delete(k),
      dispatchEvent() {}
    }
  }
  context.Element = class {
    closest() { return this }
    matches() { return false }
  }
  runInNewContext(source, context)
  const dispose = factory().installMobileSkin('body{}', '.native{}')
  // Outer portrait PWA (466x678): compact touch dock enabled, never activates web side-rail.
  assert.equal(attrs.has('data-dsh-side-rail'), false)
  assert.equal(attrs.get('data-dsh-touch-mobile'), '1')
  assert.equal(attrs.get('data-dsh-touch-compact'), '1')
  assert.equal(attrs.get('data-dsh-dock-compact'), 'collapsed')
  // Inner landscape PWA (951x669): compact touch active, no web side-rail.
  size = { w: 951, h: 669 }; saEdge = 'right'
  context.__dshMobileSkin.refresh()
  assert.equal(attrs.has('data-dsh-side-rail'), false)
  assert.equal(attrs.get('data-dsh-touch-compact'), '1')
  // Without the gateway PWA script, a focused editor and a short viewport trigger web fallback.
  delete context.__dshPwa
  context.document.activeElement = new context.Element()
  context.window.visualViewport = { height: 400 }
  context.__dshMobileSkin.refresh()
  assert.equal(attrs.get('data-dsh-keyboard'), 'open')
  assert.equal(styleWrites.get('--dsh-vv-height'), '400px')
  styleWrites.clear()
  // Native iOS 27 shell (app/ios): detected in diagnostics even before coarse media match.
  coarse = false; attrs.set('data-dsh-ios-native-shell', '1')
  attrs.set('data-dsh-native-bar', 'vertical')
  context.__dshMobileSkin.refresh()
  assert.equal(attrs.get('data-dsh-touch-mobile'), '1')
  assert.equal(attrs.has('data-dsh-dock-compact'), false, 'native menu triggers retain their dock anchors')
  assert.equal(context.__dshMobileSkin.getState().iosNativeShell, true)
  assert.equal(attrs.has('data-dsh-keyboard'), false)
  assert.equal(styleWrites.has('--dsh-vv-height'), false)
  // Desktop wide fine-pointer stays untouched.
  delete context.window.visualViewport
  attrs.delete('data-dsh-ios-native-shell')
  attrs.delete('data-dsh-native-bar')
  coarse = false; size = { w: 1440, h: 900 }; saEdge = 'none'
  context.__dshMobileSkin.refresh()
  assert.equal(attrs.has('data-dsh-side-rail'), false)
  assert.equal(attrs.has('data-dsh-touch-mobile'), false)
  dispose()
})
