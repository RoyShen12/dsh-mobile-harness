import Foundation

/// Injected into WKWebView at document start and document end.
/// Exposes `window.DshApp` (compatible with the plugin's Remote panel), marks the document as
/// hosted inside the native iOS 27 Duo shell, streams live conversation chrome state back to SwiftUI,
/// and dispatches native toolbar clicks directly onto the host's real React controls.
enum DSHBridgeScript {
    static let earlySource = #"""
    ;(function () {
      if (window.__dshIosEarlyInstalled) return;
      window.__dshIosEarlyInstalled = true;
      var root = document.documentElement;
      if (root) {
        root.setAttribute('data-dsh-ios-native-shell', '1');
        root.setAttribute('data-dsh-native-bar', 'horizontal');
      }
      function post(type, payload) {
        try {
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dshBridge;
          if (handler) handler.postMessage({ type: type, payload: payload || {} });
        } catch (_) {}
      }
      window.DshApp = Object.assign(window.DshApp || {}, {
        platform: 'ios',
        nativeChrome: true,
        openSettings: function () { post('openSettings', {}); }
      });
    })();
    """#

    static let mainSource = #"""
    ;(function () {
      if (window.__dshNativeBridge) return;

      function post(type, payload) {
        try {
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dshBridge;
          if (handler) handler.postMessage({ type: type, payload: payload || {} });
        } catch (_) {}
      }

      function findFirst(selectors) {
        for (var i = 0; i < selectors.length; i++) {
          var el = document.querySelector(selectors[i]);
          if (el) return el;
        }
        return null;
      }

      function isVisible(el) {
        if (!el) return false;
        var cs = getComputedStyle(el);
        return cs.display !== 'none' && cs.visibility !== 'hidden';
      }

      function findButtonByLabel(container, labels) {
        if (!container) return null;
        var buttons = container.querySelectorAll('button, [role="button"]');
        for (var i = 0; i < buttons.length; i++) {
          var b = buttons[i];
          var aria = (b.getAttribute('aria-label') || b.getAttribute('title') || b.textContent || '').trim();
          for (var j = 0; j < labels.length; j++) {
            if (aria === labels[j] || aria.indexOf(labels[j]) !== -1) return b;
          }
        }
        return null;
      }

      function collectState() {
        var header = document.querySelector('header[data-window-drag]');
        var hasTitleRow = Boolean(header && header.querySelector('[class*="_titleRow"]'));
        var frame = document.querySelector('[class*="_frame"]');
        var drawerMode = Boolean(frame && frame.hasAttribute('data-sidebar-drawer'));
        var drawerOpen = Boolean(drawerMode && !frame.hasAttribute('data-sidebar-collapsed'));
        var opener = document.querySelector('[data-sidebar-opener]');

        var crumbs = header && header.querySelector('[class*="_crumbs"]');
        var titleText = '';
        if (crumbs) {
          titleText = (crumbs.textContent || '').replace(/\s+/g, ' ').trim();
        }
        if (!titleText) {
          var rawTitle = (document.title || '').replace(/\s*[—·-]\s*DeepSeek Harness$/i, '').trim();
          titleText = rawTitle || 'DSH Remote';
        }

        var tabNodes = header ? Array.prototype.slice.call(header.querySelectorAll('[role="tablist"] [role="tab"]')) : [];
        var tabs = tabNodes.map(function (node, index) {
          return {
            index: index,
            title: (node.textContent || '').trim(),
            selected: node.getAttribute('aria-selected') === 'true'
          };
        }).filter(function (item) { return item.title.length > 0; });

        var cornerBtn = header && header.querySelector('[class*="_headerCorner"] button, [data-sidebar-right-expand], [data-sidebar-right-toggle]');
        var rightbarOpen = Boolean(
          (frame && !frame.hasAttribute('data-rightbar-collapsed') && document.querySelector('[data-rightbar-col]'))
          || document.querySelector('[data-sidebar-right-open="true"]')
        );
        var utilities = header && header.querySelector('[class*="_headerUtilities"]');
        var splitBtn = findButtonByLabel(utilities, ['分屏', 'Split']) || findButtonByLabel(document, ['退出分屏', 'Exit split']);
        var moreBtn = findButtonByLabel(utilities, ['更多操作', 'More actions', '更多']);
        var moreViewsBtn = header && header.querySelector('[class*="_tabs"] button[aria-label*="更多"], [class*="_viewsMoreAnchor"] button');

        var rootStyle = getComputedStyle(document.documentElement);
        var bodyStyle = document.body ? getComputedStyle(document.body) : null;
        var bg = rootStyle.getPropertyValue('--dsw-alias-bg-base').trim()
          || (bodyStyle && bodyStyle.backgroundColor)
          || '#0e1014';
        var isDark = (function () {
          var probe = (bodyStyle && bodyStyle.backgroundColor) || bg;
          var m = probe.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)/);
          if (m) {
            var lum = (0.299 * Number(m[1]) + 0.587 * Number(m[2]) + 0.114 * Number(m[3])) / 255;
            return lum < 0.5;
          }
          if (bg.charAt(0) === '#' && (bg.length === 7 || bg.length === 4)) {
            var h = bg.length === 4
              ? [bg[1]+bg[1], bg[2]+bg[2], bg[3]+bg[3]]
              : [bg.slice(1,3), bg.slice(3,5), bg.slice(5,7)];
            var lum2 = (0.299 * parseInt(h[0], 16) + 0.587 * parseInt(h[1], 16) + 0.114 * parseInt(h[2], 16)) / 255;
            return lum2 < 0.5;
          }
          return document.documentElement.hasAttribute('data-ds-dark-theme');
        })();

        var rectOf = function (sel) {
          var el = document.querySelector(sel);
          if (!el) return null;
          var r = el.getBoundingClientRect();
          var cs = getComputedStyle(el);
          return {
            x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.width), h: Math.round(r.height),
            pl: cs.paddingLeft, pr: cs.paddingRight, pt: cs.paddingTop, pb: cs.paddingBottom
          };
        };

        return {
          inConversation: hasTitleRow,
          title: titleText,
          hasDrawerOpener: Boolean(opener && drawerMode),
          drawerOpen: drawerOpen,
          hasRightbar: Boolean(cornerBtn),
          rightbarOpen: rightbarOpen,
          hasSplit: Boolean(splitBtn && isVisible(splitBtn) && window.innerWidth >= 600),
          hasMoreActions: Boolean(moreBtn),
          hasMoreViews: Boolean(moreViewsBtn),
          tabs: tabs,
          isDark: isDark,
          bg: bg,
          diag: {
            vw: window.innerWidth,
            vh: window.innerHeight,
            skinVer: window.__dshMobileSkin && window.__dshMobileSkin.version || null,
            saTop: rootStyle.getPropertyValue('--dsh-sa-top').trim(),
            saRight: rootStyle.getPropertyValue('--dsh-sa-right').trim(),
            saBottom: rootStyle.getPropertyValue('--dsh-sa-bottom').trim(),
            saLeft: rootStyle.getPropertyValue('--dsh-sa-left').trim(),
            attrs: {
              shell: document.documentElement.getAttribute('data-dsh-ios-native-shell'),
              bar: document.documentElement.getAttribute('data-dsh-native-bar'),
              pwaIos: document.documentElement.hasAttribute('data-dsh-pwa-ios'),
              mobile: document.documentElement.hasAttribute('data-dru-mobile')
            },
            root: rectOf('#root'),
            frame: rectOf('[class*="_frame"]'),
            scroll: rectOf('[data-conversation-scroll]'),
            seat: rectOf('[data-composer-seat]'),
            card: rectOf('[data-composer-card]'),
            header: rectOf('header[data-window-drag]')
          }
        };
      }

      var lastJson = '';
      var scheduled = false;

      function emitNow() {
        scheduled = false;
        clampPopoversToSafeArea();
        var state = collectState();
        var serialized = JSON.stringify(state);
        if (serialized !== lastJson) {
          lastJson = serialized;
          post('state', state);
        }
      }

      function scheduleEmit() {
        if (scheduled) return;
        scheduled = true;
        requestAnimationFrame(emitNow);
      }

      function setBarMode(mode) {
        document.documentElement.setAttribute('data-dsh-native-bar', mode || 'horizontal');
        if (window.__dshMobileSkin && typeof window.__dshMobileSkin.refresh === 'function') {
          window.__dshMobileSkin.refresh();
        }
        scheduleEmit();
      }

      function clampPopoversToSafeArea() {
        var saRight = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--dsh-sa-right')) || 0;
        var saTop = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--dsh-sa-top')) || 0;
        var maxRight = window.innerWidth - saRight - 10;
        var menus = document.querySelectorAll('[role="menu"], [role="listbox"]');
        for (var i = 0; i < menus.length; i++) {
          var m = menus[i];
          var r = m.getBoundingClientRect();
          if (r.width === 0 || r.height === 0) continue;
          var target = m.closest('[data-radix-popper-content-wrapper]') || m;
          if (r.right > maxRight) {
            var shift = Math.ceil(r.right - maxRight);
            var curLeft = parseFloat(getComputedStyle(target).left);
            if (!isNaN(curLeft)) {
              target.style.left = Math.max(8, curLeft - shift) + 'px';
            } else {
              target.style.marginRight = (saRight + 10) + 'px';
            }
          }
          if (r.top < saTop + 6) {
            var curTop = parseFloat(getComputedStyle(target).top);
            if (!isNaN(curTop)) target.style.top = (saTop + 8) + 'px';
          }
        }
      }

      function invoke(action, arg) {
        var header = document.querySelector('header[data-window-drag]');
        if (action === 'toggleSidebar') {
          var opener = document.querySelector('[data-sidebar-opener]');
          var frame = document.querySelector('[class*="_frame"][data-sidebar-drawer]');
          if (frame && !frame.hasAttribute('data-sidebar-collapsed')) {
            var closeInDrawer = frame.querySelector('[class*="_sidebarCol"] button[aria-label*="收起"], [class*="_sidebarCol"] button[aria-label*="Collapse"], [data-sidebar-mask]');
            if (closeInDrawer) {
              closeInDrawer.click();
              if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
              scheduleEmit();
              return;
            }
          }
          if (opener) {
            opener.click();
            if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
          } else {
            var fallback = findButtonByLabel(document, ['打开侧边栏', '展开侧边栏', '收起侧边栏', 'Open sidebar']);
            if (fallback) fallback.click();
          }
          scheduleEmit();
          return;
        }
        if (action === 'selectTab') {
          var tabs = header ? header.querySelectorAll('[role="tablist"] [role="tab"]') : [];
          var target = tabs[Number(arg) || 0];
          if (target) target.click();
          scheduleEmit();
          return;
        }
        if (action === 'toggleRightbar') {
          var closeBtn = document.querySelector('[data-sidebar-right-open="true"] [data-sidebar-right-toggle]');
          var cornerBtn = header && header.querySelector('[class*="_headerCorner"] button, [data-sidebar-right-expand]');
          (closeBtn || cornerBtn)?.click();
          scheduleEmit();
          return;
        }
        if (action === 'toggleSplit') {
          var splitBtn = findButtonByLabel(header && header.querySelector('[class*="_headerUtilities"]'), ['分屏', 'Split'])
            || findButtonByLabel(document, ['退出分屏', 'Exit split']);
          if (splitBtn) splitBtn.click();
          scheduleEmit();
          return;
        }
        if (action === 'openMoreActions') {
          var moreBtn = findButtonByLabel(header && header.querySelector('[class*="_headerUtilities"]'), ['更多操作', 'More actions', '更多']);
          if (moreBtn) {
            moreBtn.click();
            requestAnimationFrame(function () {
              clampPopoversToSafeArea();
              setTimeout(clampPopoversToSafeArea, 60);
            });
          }
          scheduleEmit();
          return;
        }
        if (action === 'openMoreViews') {
          var viewsBtn = header && header.querySelector('[class*="_tabs"] button[aria-label*="更多"], [class*="_viewsMoreAnchor"] button');
          if (viewsBtn) {
            viewsBtn.click();
            requestAnimationFrame(function () {
              clampPopoversToSafeArea();
              setTimeout(clampPopoversToSafeArea, 60);
            });
          }
          scheduleEmit();
          return;
        }
      }

      window.__dshNativeBridge = {
        invoke: invoke,
        setBarMode: setBarMode,
        syncNow: emitNow
      };

      var observer = new MutationObserver(scheduleEmit);
      observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['aria-selected', 'data-sidebar-drawer', 'data-sidebar-collapsed', 'data-rightbar-collapsed', 'data-sidebar-right-open', 'style', 'class', 'data-ds-dark-theme']
      });
      window.addEventListener('resize', scheduleEmit);
      window.addEventListener('hashchange', scheduleEmit);
      window.addEventListener('popstate', scheduleEmit);
      scheduleEmit();
    })();
    """#
}
