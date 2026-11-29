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

      var sidebarSelector = '[class*="_sidebarCol"]';
      var buttonSelector = 'button, [role="button"]';
      var rightbarOpenSelector = '[data-sidebar-right-expand]:not(:disabled), [class*="_headerCorner"] button:not(:disabled)';
      var rightbarCloseSelector = '[data-sidebar-right-open="true"] [data-sidebar-right-toggle]';
      var moreViewsSelector = 'button[class*="_viewsMore"][aria-haspopup="menu"], [class*="_tabs"] button[aria-label*="更多"], [class*="_viewsMoreAnchor"] button';
      var newSessionLabels = ['新会话', '新建会话', 'New chat', 'New session'];
      var permissionPattern = /权限|自动|手动|确认|只读|\b(?:plan|auto|full|permission)\b/i;
      var attachPattern = /附件|文件|图片|\b(?:attachment|attach|add)\b/i;
      var modelPattern = /模型|\b(?:model|openai|anthropic|deepseek|claude|gpt|gemini|grok|qwen|copilot|codex|o[134]|llama|mistral|glm|kimi|minimax|doubao)\b/i;
      var composerOtherPattern = /发送|停止|语音|麦克风|录音|移除|删除|\b(?:send|stop|mic|microphone|voice|dictation|record|remove|delete)\b/i;
      var costPattern = /[$¥￥]\s*\d[\d,]*(?:\.\d+)?/;
      var contextPattern = /\d+(?:\.\d+)?\s*%/;

      function cleanText(value) {
        return (value || '').replace(/\s+/g, ' ').trim();
      }

      function elementLabels(el) {
        if (!el) return [];
        return [el.textContent, el.getAttribute('aria-label'), el.getAttribute('title')]
          .map(cleanText).filter(Boolean);
      }

      function firstMatch(container, selector, predicate) {
        if (!container) return null;
        return Array.prototype.find.call(container.querySelectorAll(selector), predicate) || null;
      }

      function hasLabel(el, pattern) {
        return elementLabels(el).some(function (label) { return pattern.test(label); });
      }

      function findNewSession(sidebar) {
        var matches = function (button) {
          return elementLabels(button).some(function (label) {
            return newSessionLabels.some(function (name) {
              return label.toLowerCase().indexOf(name.toLowerCase()) !== -1;
            });
          });
        };
        return firstMatch(sidebar, buttonSelector, matches) || firstMatch(document, buttonSelector, matches);
      }

      function composerControls() {
        var card = document.querySelector('[data-composer-card]');
        var dock = document.querySelector('[data-composer-dock]');
        var findControl = function (matches) {
          var available = function (el) { return !el.closest('[hidden]') && matches(el); };
          return firstMatch(card, buttonSelector, available) || firstMatch(dock, buttonSelector, available);
        };
        var isPermission = function (el) {
          return el.closest('[data-slot="conversation.input.permission"]') || hasLabel(el, permissionPattern);
        };
        var isAttach = function (el) {
          return el.matches('button[class*="_add"][aria-haspopup="listbox"]')
            || (!hasLabel(el, composerOtherPattern) && elementLabels(el).some(function (label) {
              return label === '+' || attachPattern.test(label);
            }));
        };
        var isModelCandidate = function (el) {
          return !isPermission(el) && !isAttach(el) && !hasLabel(el, composerOtherPattern)
            && !hasLabel(el, costPattern) && !hasLabel(el, contextPattern);
        };
        var costButton = dock && dock.querySelector('.dshbill-anchor > button.dshbill-pill')
          || firstMatch(dock, buttonSelector, function (el) { return hasLabel(el, costPattern); });
        var contextButton = dock && dock.querySelector('span[class*="_root"] > button[class*="_trigger"][aria-haspopup="dialog"]')
          || firstMatch(dock, buttonSelector, function (el) { return hasLabel(el, contextPattern); });
        var dockText = cleanText(dock && dock.textContent);
        return {
          model: findControl(function (el) { return el.closest('[data-slot="conversation.input.model"]'); })
            || findControl(function (el) { return isModelCandidate(el) && hasLabel(el, modelPattern); })
            || firstMatch(card, buttonSelector, function (el) {
              return !el.closest('[hidden]') && isModelCandidate(el)
                && el.hasAttribute('aria-haspopup') && el.getAttribute('aria-haspopup') !== 'false';
            }),
          permission: findControl(function (el) { return el.closest('[data-slot="conversation.input.permission"]'); }) || findControl(isPermission),
          attach: findControl(function (el) { return el.matches('button[class*="_add"][aria-haspopup="listbox"]'); }) || findControl(isAttach),
          costDetail: costButton || contextButton || firstMatch(dock, buttonSelector, function (el) {
            return hasLabel(el, /费用|上下文|\b(?:cost|context)\b/i);
          }),
          costText: ((elementLabels(costButton).join(' ') + ' ' + dockText).match(costPattern) || [''])[0],
          contextText: ((elementLabels(contextButton).join(' ') + ' ' + dockText).match(contextPattern) || [''])[0]
        };
      }

      function collectState() {
        var header = document.querySelector('header[data-window-drag]');
        var hasTitleRow = Boolean(header && header.querySelector('[class*="_titleRow"]'));
        var frame = document.querySelector('[class*="_frame"]');
        var drawerMode = Boolean(frame && frame.hasAttribute('data-sidebar-drawer'));
        var drawerOpen = Boolean(frame && !frame.hasAttribute('data-sidebar-collapsed'));
        var opener = document.querySelector('[data-sidebar-opener]');
        var sidebar = document.querySelector(sidebarSelector);
        var controls = composerControls();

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

        var cornerBtn = header && header.querySelector(rightbarOpenSelector);
        var closeRightbarBtn = document.querySelector(rightbarCloseSelector);
        var rightbarOpen = Boolean(
          (frame && !frame.hasAttribute('data-rightbar-collapsed') && document.querySelector('[data-rightbar-col]'))
          || document.querySelector('[data-sidebar-right-open="true"]')
        );
        var utilities = header && header.querySelector('[class*="_headerUtilities"]');
        var exitSplitBtn = findButtonByLabel(document, ['退出分屏', 'Exit split']);
        var splitBtn = exitSplitBtn || findButtonByLabel(utilities, ['分屏', 'Split']);
        var moreBtn = moreActionsButton(header);
        var moreViewsBtn = header && header.querySelector(moreViewsSelector);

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
          hasSidebarToggle: Boolean(opener || sidebar),
          drawerOpen: drawerOpen,
          hasNewSession: Boolean(findNewSession(sidebar)),
          modelLabel: elementLabels(controls.model)[0] || '',
          permissionLabel: elementLabels(controls.permission)[0] || '',
          costText: controls.costText,
          contextText: controls.contextText,
          hasModelPicker: Boolean(controls.model),
          hasPermissionPicker: Boolean(controls.permission),
          hasAttach: Boolean(controls.attach),
          hasRightbar: Boolean(cornerBtn || closeRightbarBtn),
          rightbarOpen: rightbarOpen,
          hasSplit: Boolean(splitBtn && isVisible(splitBtn) && window.innerWidth >= 600),
          splitOpen: Boolean(exitSplitBtn),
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

      var keyboardRevealTimer;

      function revealActiveEditor(px) {
        var editor = document.activeElement;
        if (!editor || !(editor.isContentEditable || editor.matches('textarea, input'))) return false;
        var rect = editor.getBoundingClientRect();
        if (rect.height === 0) return false;
        var keyboardTop = document.documentElement.clientHeight - px;
        // Scroll only an inner container; moving the document can trigger another WebKit reveal.
        for (var scroller = editor.parentElement; scroller && scroller !== document.body; scroller = scroller.parentElement) {
          if (scroller.scrollHeight <= scroller.clientHeight || !/^(auto|scroll|overlay)$/.test(getComputedStyle(scroller).overflowY)) continue;
          var box = scroller.getBoundingClientRect();
          var top = Math.max(0, box.top + scroller.clientTop);
          var bottom = Math.min(keyboardTop, box.top + scroller.clientTop + scroller.clientHeight);
          if (bottom <= top) return false;
          var delta = rect.bottom > bottom ? rect.bottom - bottom : Math.min(0, rect.top - top);
          if (delta) {
            var previousTop = scroller.scrollTop;
            scroller.scrollTop += delta;
            return scroller.scrollTop !== previousTop;
          }
        }
        return false;
      }

      function setKeyboard(px, durationMs) {
        clearTimeout(keyboardRevealTimer);
        var root = document.documentElement;
        // Measure the transcript before the keyboard padding changes its scroll range.
        var scroll = px > 0 ? document.querySelector('[data-conversation-scroll]') : null;
        var startTop = scroll ? scroll.scrollTop : 0;
        var nearBottom = scroll && scroll.scrollHeight - scroll.clientHeight - startTop <= 48;

        root.style.setProperty('--dsh-ios-kb', px + 'px');
        root.style.setProperty('--dsh-ios-kb-dur', durationMs + 'ms');
        if (px <= 0) {
          root.removeAttribute('data-dsh-ios-kb');
          return;
        }
        root.setAttribute('data-dsh-ios-kb', '1');
        keyboardRevealTimer = setTimeout(function () {
          if (revealActiveEditor(px)) return;
          // Leave readers in place if they were reading history or scrolled up during the transition.
          if (nearBottom && scroll.isConnected && scroll.scrollTop >= startTop - 1) {
            scroll.scrollTop = scroll.scrollHeight - scroll.clientHeight;
          }
        }, Math.min(durationMs, 260));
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

      function moreActionsButton(header) {
        return header && (header.querySelector('button[class*="_headerMenuButton"]')
          || findButtonByLabel(header.querySelector('[class*="_headerUtilities"]'), ['更多操作', 'More actions', '更多']));
      }

      function clickPopoverTrigger(button) {
        if (!button) return;
        button.click();
        requestAnimationFrame(function () {
          clampPopoversToSafeArea();
          setTimeout(clampPopoversToSafeArea, 60);
        });
      }

      function sidebarToggleButton() {
        var frame = document.querySelector('[class*="_frame"]');
        var sidebar = document.querySelector(sidebarSelector);
        var opener = document.querySelector('[data-sidebar-opener]');
        var railToggle = sidebar && sidebar.querySelector('[data-sidebar-toggle]');
        var findAria = function (pattern) {
          return firstMatch(sidebar, buttonSelector, function (el) {
            return pattern.test(el.getAttribute('aria-label') || '');
          });
        };
        if (!frame || frame.hasAttribute('data-sidebar-collapsed')) {
          return opener || railToggle || findAria(/展开|打开|\b(?:expand|open)\b/i) || findAria(/侧边栏|sidebar/i)
            || (sidebar && sidebar.querySelector(buttonSelector));
        }
        return railToggle || findAria(/收起|\b(?:collapse|close)\b/i) || findAria(/侧边栏|sidebar/i)
          || document.querySelector('[data-sidebar-mask]');
      }

      var navLabels = {
        '插件': ['插件', 'Plugins'],
        '自动化任务': ['自动化任务', '自动化', 'Automations', 'Scheduled tasks'],
        '远程': ['远程', 'Remote'],
        '搜索': ['搜索', 'Search'],
        '更多': ['更多', 'More']
      };

      function matchesNavLabel(element, names) {
        return elementLabels(element).some(function (label) {
          return names.some(function (name) { return label.toLowerCase().indexOf(name.toLowerCase()) !== -1; });
        });
      }

      function openNavItem(label) {
        if (typeof label !== 'string' || !(label = cleanText(label))) return;
        var names = Array.isArray(navLabels[label]) ? navLabels[label] : [label];
        var sidebar = document.querySelector(sidebarSelector);
        var matches = function (el) { return matchesNavLabel(el, names); };
        var panelRows = 'nav[class*="_panelList"] button[class*="_panelRow"]';
        var search = label === '搜索' && sidebar && sidebar.querySelector('button[class*="_searchButton"]');
        var target = search || firstMatch(sidebar, panelRows, matches)
          || firstMatch(sidebar, buttonSelector + ', a', matches)
          || firstMatch(document, 'nav button, nav [role="button"], nav a', matches);
        if (target && (label !== '远程' || (isVisible(target) && target.getClientRects().length && !target.closest('[inert]')))) {
          target.click();
        } else if (label === '远程') {
          var frame = document.querySelector('[data-sidebar-drawer][data-sidebar-collapsed]');
          var drawerOpener = frame && document.querySelector('[data-sidebar-opener]');
          if (drawerOpener) {
            drawerOpener.click();
            requestAnimationFrame(openRemoteFromMore);
          } else {
            openRemoteFromMore();
          }
        }

        function openRemoteFromMore() {
          var currentSidebar = document.querySelector(sidebarSelector);
          var direct = firstMatch(currentSidebar, panelRows, matches);
          if (direct && isVisible(direct) && direct.getClientRects().length && !direct.closest('[inert]')) {
            direct.click();
            scheduleEmit();
            return;
          }
          var more = (currentSidebar && currentSidebar.querySelector(panelRows + '[aria-haspopup="menu"]'))
            || firstMatch(currentSidebar, buttonSelector, function (el) { return matchesNavLabel(el, navLabels['更多']); });
          if (!more) {
            if (direct) direct.click();
            scheduleEmit();
            return;
          }
          clickPopoverTrigger(more);
          setTimeout(function () {
            var item = firstMatch(document, '[role="menuitem"]', function (el) {
              return isVisible(el) && el.getClientRects().length && matches(el);
            });
            if (item) item.click();
            scheduleEmit();
          }, 150);
        }
      }

      function invoke(action, arg) {
        var header = document.querySelector('header[data-window-drag]');
        if (action === 'toggleSidebar') {
          var button = sidebarToggleButton();
          if (button) {
            button.click();
            if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
          }
          scheduleEmit();
          return;
        }
        if (action === 'newSession') {
          var newSession = findNewSession(document.querySelector(sidebarSelector));
          if (newSession) newSession.click();
          scheduleEmit();
          return;
        }
        if (action === 'openModelPicker' || action === 'openPermissionPicker' || action === 'openAttach' || action === 'openCostDetail') {
          var controls = composerControls();
          var buttonByAction = {
            openModelPicker: controls.model,
            openPermissionPicker: controls.permission,
            openAttach: controls.attach,
            openCostDetail: controls.costDetail
          };
          clickPopoverTrigger(buttonByAction[action]);
          scheduleEmit();
          return;
        }
        if (action === 'openNavItem') {
          openNavItem(arg);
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
          var closeBtn = document.querySelector(rightbarCloseSelector);
          var cornerBtn = header && header.querySelector(rightbarOpenSelector);
          (closeBtn || cornerBtn)?.click();
          scheduleEmit();
          return;
        }
        if (action === 'toggleSplit') {
          var splitBtn = findButtonByLabel(document, ['退出分屏', 'Exit split'])
            || findButtonByLabel(header && header.querySelector('[class*="_headerUtilities"]'), ['分屏', 'Split']);
          if (splitBtn) splitBtn.click();
          scheduleEmit();
          return;
        }
        if (action === 'openMoreActions') {
          clickPopoverTrigger(moreActionsButton(header));
          scheduleEmit();
          return;
        }
        if (action === 'openMoreViews') {
          clickPopoverTrigger(header && header.querySelector(moreViewsSelector));
          scheduleEmit();
          return;
        }
      }

      window.__dshNativeBridge = {
        invoke: invoke,
        setBarMode: setBarMode,
        setKeyboard: setKeyboard,
        syncNow: emitNow
      };

      var observer = new MutationObserver(scheduleEmit);
      observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
        attributes: true,
        attributeFilter: ['aria-selected', 'aria-label', 'aria-haspopup', 'title', 'data-sidebar-drawer', 'data-sidebar-collapsed', 'data-rightbar-collapsed', 'data-sidebar-right-open', 'style', 'class', 'data-ds-dark-theme']
      });
      window.addEventListener('resize', scheduleEmit);
      window.addEventListener('hashchange', scheduleEmit);
      window.addEventListener('popstate', scheduleEmit);
      scheduleEmit();
    })();
    """#
}
