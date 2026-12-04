/*
 * WhaleBox 注入层（网页侧）。
 *
 * 执行时机：NavigationDelegate.onPageStarted —— 即 WebView 开始解析文档时，
 * 早于 onPageFinished，也早于 DSH 的 React 首次 render。这是「不能先按桌面
 * 样子闪一下」的前提：样式必须在任何一帧之前就位。
 *
 * 由 Dart 侧把 CSS 内联进 `__WBX_CSS__` 占位符后整体执行（见
 * lib/web/phone_layer.dart）。因此这个文件不需要网络请求，也不怕 CSP。
 *
 * 幂等：同一文档内重复调用只会刷新状态，不会重复绑定监听器。
 */
(function () {
  'use strict';

  var CSS = '__WBX_CSS__';
  var LAYER_VERSION = 3;
  var STYLE_ID = 'wbx-style';
  var ROOT = document.documentElement;

  function addClass(el, name) {
    if (el && el.classList && !el.classList.contains(name)) el.classList.add(name);
  }

  /* ───────────────────────── 1. 样式（一次注入） ───────────────────────── */

  function injectStyle() {
    var existing = document.getElementById(STYLE_ID);
    if (existing) {
      // 内容升级（热更新调试）时才重写，正常路径一次都不碰。
      if (existing.getAttribute('data-v') !== String(LAYER_VERSION)) {
        existing.textContent = CSS;
        existing.setAttribute('data-v', String(LAYER_VERSION));
      }
      return;
    }
    var style = document.createElement('style');
    style.id = STYLE_ID;
    style.setAttribute('data-v', String(LAYER_VERSION));
    style.textContent = CSS;
    // head 可能还没解析出来：挂到 documentElement 上同样生效。
    (document.head || ROOT).appendChild(style);
  }

  /* ───────────────────────── 2. 视口 ───────────────────────── */

  function patchViewport() {
    var meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement('meta');
      meta.setAttribute('name', 'viewport');
      (document.head || ROOT).appendChild(meta);
    }
    // viewport-fit=cover 让 env(safe-area-inset-*) 有意义；
    // user-scalable=no 与 maximum-scale=1 关掉双指缩放（原生侧也关了）。
    meta.setAttribute(
      'content',
      'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover'
    );
  }

  /* ───────────────────────── 3. 字号下限 ───────────────────────── */

  // DSH 把正文尺寸写在 body 的 inline 变量上（ThemePresenter.apply）。手机上
  // 我们要求正文 ≥15px：只在它更小时抬到 15px，用户自己调大过就不动。
  function syncFontFloor() {
    var body = document.body;
    if (!body || !body.style) return;
    var current = body.style.getPropertyValue('--dsh-content-font-size');
    var px = parseFloat(current);
    if (!isNaN(px) && px >= 15) {
      addClass(ROOT, 'wbx-font-user');
      return;
    }
    if (isNaN(px) || px < 15) {
      body.style.setProperty('--dsh-content-font-size', '15px');
    }
  }

  /* ───────────────────────── 4. 原生桥 ───────────────────────── */

  var seq = 0;
  var pending = Object.create(null);

  // 白名单必须和 Dart 侧 native_bridge.dart 的 _handlers 完全一致。
  var METHODS = [
    'camera',
    'scan',
    'notify',
    'share',
    'clipboard',
    'pickFile',
    'saveFile'
  ];

  // 客户端超时比原生侧（25s）长，让原生侧先返回结构化错误。
  var CALL_TIMEOUT_MS = 30000;

  function settle(id, ok, payload) {
    var entry = pending[id];
    if (!entry) return;
    delete pending[id];
    if (entry.timer) clearTimeout(entry.timer);
    if (ok) entry.resolve(payload === undefined ? null : payload);
    else entry.reject(normalizeError(payload));
  }

  function normalizeError(payload) {
    var code = (payload && payload.code) || 'failed';
    var message = (payload && payload.message) || '原生调用失败';
    var error = new Error(message);
    error.code = code;
    error.native = payload || null;
    return error;
  }

  function call(method, args) {
    return new Promise(function (resolve, reject) {
      if (METHODS.indexOf(method) === -1) {
        reject(normalizeError({ code: 'failed', message: '未知的原生方法: ' + method }));
        return;
      }
      if (typeof window.WhaleBridge === 'undefined' || !window.WhaleBridge) {
        reject(normalizeError({ code: 'failed', message: '原生桥未注入（WebView 通道缺失）' }));
        return;
      }
      var id = 'w' + Date.now().toString(36) + (++seq).toString(36);
      pending[id] = {
        resolve: resolve,
        reject: reject,
        timer: setTimeout(function () {
          settle(id, false, { code: 'failed', message: '原生调用超时（' + method + '）' });
        }, CALL_TIMEOUT_MS)
      };
      try {
        window.WhaleBridge.postMessage(JSON.stringify({ i: id, m: method, a: args || {} }));
      } catch (e) {
        settle(id, false, { code: 'failed', message: '桥调用异常: ' + (e && e.message) });
      }
    });
  }

  function installBridge() {
    // Dart 侧回调入口。必须挂在 window 上，runJavaScript 才能调到。
    window.__wbxSettle = settle;

    var api = {
      version: String(LAYER_VERSION),
      isNative: true,
      methods: METHODS.slice(),
      call: call
    };
    METHODS.forEach(function (name) {
      api[name] = function (args) {
        return call(name, args);
      };
    });
    // 语义化的便捷封装，网页里写起来短。
    api.clipboard = {
      read: function () { return call('clipboard', { op: 'read' }); },
      write: function (text) { return call('clipboard', { op: 'write', text: text }); }
    };
    window.WhaleNative = api;
  }

  /* ───────────────────────── 5. 与网页交互的工具 ───────────────────────── */

  function composerRoot() {
    return document.querySelector('[data-shell-bottom]') || document.body;
  }

  function findComposer() {
    var scope = composerRoot();
    if (!scope) return null;
    return scope.querySelector(
      'textarea, [contenteditable="true"], [contenteditable=""], input[type="text"]'
    );
  }

  // 把文字塞进网页的输入框。DSH 的 composer 是受控组件，因此必须走
  // 「原生 setter + input 事件」或 execCommand，直接改 value 不会触发框架更新。
  function compose(text) {
    if (typeof text !== 'string') return false;
    var el = findComposer();
    if (!el) return false;
    try { el.focus(); } catch (e) { /* 聚焦失败不影响写入 */ }
    var tag = (el.tagName || '').toUpperCase();
    if (tag === 'TEXTAREA' || tag === 'INPUT') {
      var proto = tag === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      var descriptor = Object.getOwnPropertyDescriptor(proto, 'value');
      if (descriptor && descriptor.set) descriptor.set.call(el, text);
      else el.value = text;
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    }
    // contenteditable：insertText 会走浏览器的 beforeinput 链，React 认这个。
    try {
      document.execCommand('insertText', false, text);
      return true;
    } catch (e) {
      return false;
    }
  }

  // 把一张图作为附件塞进网页。做法是构造一个 File 并写进页面里现有的
  // <input type="file">，再派发 change —— 这样不依赖 DSH 内部的上传 API。
  function attach(dataUrl, name, mime) {
    if (typeof dataUrl !== 'string' || dataUrl.indexOf('base64,') === -1) return false;
    var input = document.querySelector('input[type="file"]');
    if (!input) return false;
    try {
      var base64 = dataUrl.slice(dataUrl.indexOf('base64,') + 7);
      var binary = atob(base64);
      var bytes = new Uint8Array(binary.length);
      for (var i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
      var file = new File([bytes], name || 'image.jpg', { type: mime || 'image/jpeg' });
      var transfer = new DataTransfer();
      transfer.items.add(file);
      input.files = transfer.files;
      input.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    } catch (e) {
      return false;
    }
  }

  window.__wbxCompose = compose;
  window.__wbxAttach = attach;
  window.__wbxFindComposer = findComposer;

  /* ───────────────────────── 6. 键盘与焦点 ───────────────────────── */

  function onFocusIn(event) {
    var target = event.target;
    if (!target || !target.matches) return;
    if (!target.matches('textarea, input, [contenteditable="true"], [contenteditable=""]')) return;
    // 等键盘动画走完再滚，否则按键盘弹起前的可视高度算位置，输入框还是被遮。
    setTimeout(function () {
      try {
        target.scrollIntoView({ block: 'center', behavior: 'smooth' });
      } catch (e) {
        try { target.scrollIntoView(); } catch (e2) { /* 放弃 */ }
      }
    }, 260);
  }

  /* ───────────────────────── 7. 消息容器观察 ───────────────────────── */

  // 只观察消息容器的「直接子节点」。全树 MutationObserver 在长会话里会把
  // 主线程拖死（每个 token 都触发一次回调），这里刻意不做。
  function findMessageContainer() {
    var center =
      document.querySelector('[class*="centerCol"]') ||
      document.querySelector('[data-shell-bottom]');
    if (!center) return null;
    var candidates = center.querySelectorAll('*');
    var limit = Math.min(candidates.length, 400);
    var best = null;
    var bestDepth = -1;
    for (var i = 0; i < limit; i++) {
      var el = candidates[i];
      var style;
      try { style = getComputedStyle(el); } catch (e) { continue; }
      var scrollable = style.overflowY === 'auto' || style.overflowY === 'scroll';
      if (!scrollable) continue;
      if (el.scrollHeight <= el.clientHeight + 8) continue;
      var depth = 0;
      var node = el;
      while (node && node.parentElement) { depth++; node = node.parentElement; }
      if (depth > bestDepth) { bestDepth = depth; best = el; }
    }
    return best;
  }

  var observed = null;

  function pinScroll() {
    if (!observed) return;
    // 用户已经往上翻看历史时不要抢滚动位置。
    var nearBottom = observed.scrollHeight - observed.scrollTop - observed.clientHeight < 160;
    if (!nearBottom) return;
    try { observed.scrollTop = observed.scrollHeight; } catch (e) { /* 忽略 */ }
  }

  function startObserving() {
    var container = findMessageContainer();
    if (!container) return false;
    if (observed === container) return true;
    if (observed && observed.__wbxObserver) {
      observed.__wbxObserver.disconnect();
    }
    var observer = new MutationObserver(function () { pinScroll(); });
    // 关键：subtree 不开。只关心消息列表直接加了/删了节点。
    observer.observe(container, { childList: true, subtree: false });
    container.__wbxObserver = observer;
    observed = container;
    return true;
  }

  // SPA 会在首屏之后才渲染出聊天区，用低频轮询补一次观察（最多 40 次，约 8s）。
  var pollCount = 0;
  function pollForContainer() {
    if (startObserving()) return;
    if (++pollCount > 40) return;
    setTimeout(pollForContainer, 200);
  }

  /* ───────────────────── 9. 附件菜单（拍照 / 扫码） ───────────────────── */

  // 不硬绑 dsh 的选择器：只认「输入区」这个语义锚点 [data-shell-bottom]，
  // 在其中插一行自己的按钮。插不进去就退化成「长按输入框直接拍照」。
  var ATTACH_ROW_ID = 'wbx-attach-row';

  function ensureAttachRow() {
    if (document.getElementById(ATTACH_ROW_ID)) return true;
    // 宿主优先找 composer 卡片本身（输入框往上几层里带 composer/input 的那层）：
    // 真 dsh web 的 [data-shell-bottom] 在页面最底部，而首页的 composer 是居中的，
    // 插到 shell-bottom 会让「拍照 / 扫码」孤零零悬在屏幕左下角（实测如此）。
    var host = findComposerHost() || document.querySelector('[data-shell-bottom]');
    if (!host) return false;

    var row = document.createElement('div');
    row.id = ATTACH_ROW_ID;
    row.setAttribute('data-wbx-attach', '1');

    [['camera', '拍照'], ['scan', '扫码']].forEach(function (pair) {
      var action = pair[0];
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'wbx-attach-btn';
      btn.setAttribute('data-wbx-action', action);
      btn.textContent = pair[1];
      btn.addEventListener('click', function (event) {
        // 拦下来，别让它冒泡到 dsh 自己的附件按钮逻辑里。
        event.preventDefault();
        event.stopPropagation();
        if (action === 'camera') triggerCameraInput();
        else scanIntoComposer();
      });
      row.appendChild(btn);
    });

    host.appendChild(row);
    return true;
  }

  // composer 卡片：从 textarea 往上找带 composer/input 类名的容器。
  function findComposerHost() {
    var ta = document.querySelector('textarea');
    if (!ta) return null;
    var node = ta.parentElement;
    for (var i = 0; i < 8 && node; i++) {
      var cls = (node.className && node.className.toString) ? node.className.toString() : '';
      if (node.hasAttribute && (node.hasAttribute('data-composer') || /composer|inputRow|prompt/i.test(cls))) {
        return node;
      }
      node = node.parentElement;
    }
    return ta.parentElement;
  }

  // 隐藏的 file input + capture=environment：点它就会打到 WebView 的
  // onShowFileChooser，原生侧据此打开相机。网页自己的附件流程照旧跑。
  function triggerCameraInput() {
    var input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.setAttribute('capture', 'environment');
    input.style.position = 'fixed';
    input.style.left = '-9999px';
    input.style.opacity = '0';
    document.body.appendChild(input);
    input.addEventListener('change', function () {
      // 用户取消时不会触发 change，元素留着也不会泄漏——这里统一回收。
      setTimeout(function () { input.remove(); }, 0);
    });
    input.click();
  }

  function scanIntoComposer() {
    if (!window.WhaleNative || typeof window.WhaleNative.scan !== 'function') return;
    window.WhaleNative.scan()
      .then(function (result) {
        if (result && typeof result.code === 'string' && result.code.length > 0) {
          compose(result.code);
        }
      })
      .catch(function () {
        // 取消或没权限：原生侧已经提示过了，这里保持静默，不动草稿。
      });
  }

  // 兜底：注入失败时，长按输入框直接拍照（attach 直接进附件）。
  // 只有在自己的按钮插不进去时才装，避免和网页自身的「长按选词」打架。
  function installLongPressFallback() {
    if (window.__wbxLongPressInstalled) return;
    window.__wbxLongPressInstalled = true;

    var timer = null;
    function cancel() {
      if (timer) { clearTimeout(timer); timer = null; }
    }

    document.addEventListener('touchstart', function (event) {
      var target = event.target;
      if (!target || !target.closest) return;
      if (!target.closest('textarea, [contenteditable="true"], input[type="text"]')) return;
      cancel();
      timer = setTimeout(function () {
        timer = null;
        if (!window.WhaleNative || typeof window.WhaleNative.camera !== 'function') return;
        window.WhaleNative.camera({ attach: true }).catch(function () { /* 已提示 */ });
      }, 650);
    }, { passive: true });

    ['touchend', 'touchmove', 'touchcancel'].forEach(function (name) {
      document.addEventListener(name, cancel, { passive: true });
    });
  }

  function installAttachMenu() {
    var tries = 0;
    function attempt() {
      if (ensureAttachRow()) return;
      if (++tries > 20) {
        installLongPressFallback();
        return;
      }
      setTimeout(attempt, 250);
    }
    attempt();
  }

  /* ─────────────── 10. 接管网页左上角按钮 ─────────────── */

  // 不自己画按钮：dsh 本来就在左上角渲染一个（侧栏开关 / 鲸鱼图标）。
  // 自己画一个上去必然和它错位，所以直接接管它的点击、换掉它的图标。
  // 拦不到的时候原生侧会退回自绘按钮（见 WebSession.menuBound）。
  var boundLeading = null;

  function findLeadingButton() {
    var candidates = [];
    var seat = document.querySelector('[data-shell-leading]');
    if (seat) candidates.push(seat);
    var strip = document.querySelector('[class*="topStrip"]');
    if (strip) candidates.push(strip);
    var side = document.querySelector('[class*="sidebarCol"]');
    if (side) candidates.push(side);
    for (var i = 0; i < candidates.length; i++) {
      var btn = candidates[i].querySelector('button, [role="button"]');
      if (btn) return btn;
    }
    return null;
  }

  // 三条杠：和 App 图标同一套视觉语言，单色、跟随 currentColor。
  var MENU_SVG =
    '<svg id="wbx-menu-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
    'stroke-width="2" stroke-linecap="round" aria-hidden="true">' +
    '<path d="M4 7h16M4 12h16M4 17h16"/></svg>';

  function replaceLeadingIcon(btn) {
    if (!btn || btn.querySelector('#wbx-menu-icon')) return;
    var oldIcon = btn.querySelector('svg, img');
    if (oldIcon) {
      oldIcon.remove();
    } else {
      // 没有独立图标节点：清空后自己插，别把按钮里的文字留下。
      while (btn.firstChild) btn.removeChild(btn.firstChild);
    }
    var holder = document.createElement('span');
    holder.className = 'wbx-menu-icon-holder';
    holder.innerHTML = MENU_SVG;
    btn.appendChild(holder);
  }

  function requestNativeMenu() {
    try {
      if (window.WhaleMenu && typeof window.WhaleMenu.postMessage === 'function') {
        window.WhaleMenu.postMessage('open');
        return true;
      }
    } catch (e) {
      // 通道没注入：交给原生侧的自绘按钮兜底。
    }
    return false;
  }

  function bindLeadingButton() {
    var btn = findLeadingButton();
    if (!btn) return false;
    if (btn === boundLeading) return true;
    boundLeading = btn;
    btn.setAttribute('data-wbx-leading', '1');
    // 0.1.8：不再是「换图标 + 拦点击」，而是把网页这个按钮藏掉——
    // 原生在顶栏同一位置画了自己的按钮（CSS 给顶栏留 52px）。
    // 只藏不补 padding 会让标题压到原生按钮底下，两件事必须成对出现。
    btn.style.display = 'none';
    window.__wbxLeadingBound = true;
    try {
      if (window.WhaleMenu && typeof window.WhaleMenu.postMessage === 'function') {
        window.WhaleMenu.postMessage('bound');
      }
    } catch (e) { /* 通道没注入时忽略 */ }
    return true;
  }

  // 侧栏会在切页/展开收起时重建，低频补绑几次。
  function keepLeadingBound() {
    var tries = 0;
    function tick() {
      bindLeadingButton();
      if (++tries > 20) return;
      setTimeout(tick, 400);
    }
    tick();
  }

  /* ─────────────── 11. 同源取数（dshmarket API / account RPC） ─────────────── */

  // 原生侧 fetch 拿不到 WebView 的登录 cookie，所以由页面代取：同一个 origin、
  // 同一份 cookie，和 dsh 自己发请求没有区别。调用方给一个 id，回包按 id 送回。
  //
  // 0.1.14：多了第三个参数 opts（可选）。account/* 那组 RPC 是
  // `POST /api/account/<method>` + JSON body，所以必须能带 method 和 body；
  // 不传时仍然是原来的 GET，旧调用方（市场、/api/version）行为不变。
  window.__wbxFetchJson = function (path, id, opts) {
    try {
      var init = { credentials: 'same-origin', headers: { accept: 'application/json' } };
      if (opts && opts.method) init.method = String(opts.method);
      if (opts && typeof opts.body === 'string') {
        init.body = opts.body;
        init.headers['content-type'] = 'application/json';
      }
      fetch(path, init)
        .then(function (response) {
          return response.text().then(function (text) {
            var payload = { id: id, status: response.status, body: text };
            try {
              if (window.WhaleMarket && typeof window.WhaleMarket.postMessage === 'function') {
                window.WhaleMarket.postMessage(JSON.stringify(payload));
              }
            } catch (e) { /* 通道没注入时静默 */ }
          });
        })
        .catch(function (error) {
          try {
            window.WhaleMarket.postMessage(JSON.stringify({
              id: id, status: 0, error: String(error)
            }));
          } catch (e) { /* 同上 */ }
        });
    } catch (e) { /* fetch 不可用时当作失败，由原生超时兜底 */ }
  };

  /* ───────────────────────── 8. 装配 ───────────────────────── */

  function install() {
    addClass(ROOT, 'wbx-boot');
    injectStyle();
    patchViewport();
    addClass(ROOT, 'wbx-mobile');
    installBridge();

    if (!window.__wbxListenersInstalled) {
      window.__wbxListenersInstalled = true;
      document.addEventListener('focusin', onFocusIn, true);
      // body 的 style 会被 ThemePresenter 整个重写，盯住它同步字号下限。
      if (document.body) {
        new MutationObserver(function () { syncFontFloor(); }).observe(document.body, {
          attributes: true,
          attributeFilter: ['style']
        });
      }
    }

    // body 可能还没解析出来（onPageStarted 时通常是空的），分两拍补。
    syncFontFloor();
    setTimeout(syncFontFloor, 120);

    pollForContainer();
    installAttachMenu();
    keepLeadingBound();

    // 注入完成：放开首帧守卫。
    addClass(ROOT, 'wbx-ready');
    window.__wbxLayerVersion = LAYER_VERSION;
  }

  try {
    if (document.body) {
      install();
    } else {
      // 文档刚开始解析：先把样式挂上去抢首帧，DOMContentLoaded 再补其余。
      addClass(ROOT, 'wbx-boot');
      injectStyle();
      patchViewport();
      addClass(ROOT, 'wbx-mobile');
      addEventListener('DOMContentLoaded', install, { once: true });
      // runJavaScript 不保证 DOMContentLoaded 会被等到（可能已经过了），
      // 兜底 200ms 后再装一次，install 自身幂等。
      setTimeout(function () {
        if (!window.__wbxLayerVersion) install();
      }, 200);
    }
  } catch (e) {
    // 任何异常都不能把页面留在不可见状态。
    addClass(ROOT, 'wbx-ready');
    if (window.console && console.warn) console.warn('[whalebox] inject failed', e);
  }
})();
