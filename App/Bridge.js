// 只在受信顶层页面安装；支付复用网页已有的 iOS 跳转与恢复查询。
(() => {
  'use strict'
  if (window.top !== window || location.origin !== 'https://tfamily.sdfj.org') return
  if (!/^\/(?:(?:web|sjz)(?:\/|$)|$)/.test(location.pathname)) return
  // 旧网页冷开趋势时先于会话响应读取时钟。仅在无历史的只读入口，先挂载同源榜单，
  // 等正常榜单请求结束再由 SPA 路由守卫进入详情；不模拟业务点击、不直接调用接口。
  function restoreTrend() {
    const root = '/sjz/high-member-data'
    const path = location.pathname
    const match = /^\/sjz\/high-member-data\/(artists|dynamics)\/[1-9]\d{0,18}$/.exec(path)
    if (!match || location.hash || !window.history || window.history.state != null) return
    const artist = match[1] === 'artists'
    const args = new URLSearchParams(location.search)
    const source = args.get('source') || 'TFAMILY'
    if (!['TFAMILY','QIANDAO'].includes(source)) return
    for (const [name,value] of args) {
      if (!artist || args.getAll(name).length !== 1) return
      if (name === 'source' && value === source) continue
      if (name === 'metric' && (['INTERACTION','COLLECT','LIKE','COMMENT'].includes(value) || (source === 'TFAMILY' && value === 'VIEW'))) continue
      if (name === 'at' && /^\d{4}-\d\d-\d\d[ T](?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$/.test(value)) continue
      return
    }
    const entry = root + '?source=' + source
    const target = path + location.search
    const history = window.history
    history.replaceState(null,'',entry)
    let done = false
    // 不抢用户导航；加载失败、离开或超时后不再处理。
    function stop() {
      done = true
      observer.disconnect()
      clearTimeout(deadline)
      document.removeEventListener('tfamily:page-activity',resume)
      document.removeEventListener('pointerdown',stop,true)
      window.removeEventListener('pagehide',stop)
      window.removeEventListener('load',resume)
    }
    function resume() {
      if (done) return
      if (location.pathname + location.search !== entry || location.hash) return stop()
      if (document.readyState !== 'complete' || !window.__tfamilyPageActive || document.hidden) return
      const card = document.querySelector('.high-member-page .ranking-card[aria-busy="false"]')
      if (!card) return
      const state = history.state
      stop()
      if (!card.querySelector('.ranking-head') || card.querySelector('.sjz-alert') ||
          state?.current !== entry || !Number.isSafeInteger(state.position)) return
      const next = {back:entry,current:target,forward:null,position:state.position+1,replaced:false,scroll:null}
      history.replaceState({...state,forward:target},'',entry)
      history.pushState(next,'',target)
      window.dispatchEvent(new PopStateEvent('popstate',{state:next}))
    }
    const observer = new MutationObserver(resume)
    const deadline = setTimeout(stop,20000)
    observer.observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['aria-busy']})
    document.addEventListener('tfamily:page-activity',resume)
    document.addEventListener('pointerdown',stop,true)
    window.addEventListener('pagehide',stop)
    window.addEventListener('load',resume)
  }
  restoreTrend()
  // 旧网页的黑色预览底覆盖了白色结果页；仅修正扫码结果，不影响预览与拒绝态。
  function installScanContrast() {
    syncTrendTitle()
    if (!document.head || document.getElementById('ace-scan-contrast')) return
    const style = document.createElement('style')
    style.id = 'ace-scan-contrast'
    style.textContent = '.binding-scan.result:has(> .result-card){background-color:#fff;color:#333}.sjz-app-download[aria-label="下载 ACE 高会助手"]{display:none!important}a[href="/web/mine"],a[href="/web/mine"] *{-webkit-touch-callout:none}'
    // 兼容旧网页：iOS 中文日期避免换行，趋势页为侧栏入口留位。
    style.textContent += 'a[href="/web/mine"],a[href="/web/mine"] *{-webkit-user-select:none;user-select:none}@media(max-width:800px){.high-member-sticky-controls .date-switch>input[type=date]{box-sizing:border-box;flex:0 0 125px;width:125px;max-width:125px;white-space:nowrap;padding-inline:0;font-size:14px}.high-member-sticky-controls .date-switch>.previous-date{margin-right:clamp(0px,calc((100vw - 304px)/2),80px)}.high-member-sticky-controls .date-switch>.next-date{margin-left:clamp(0px,calc((100vw - 304px)/2),80px)}html[data-ace-trend] .sjz-page > header.sjz-title,.sjz-page:has(> .sjz-card > .trend-title) > header.sjz-title{padding-left:62px}}@media(max-width:355px){.high-member-sticky-controls .date-switch>input[type=date]{font-size:12px;width:106px;max-width:106px;flex-basis:106px}}'
    // 小于 16px 的输入框在 iPhone 聚焦时可能放大整个视口，挤出发送按钮。
    style.textContent += '.message-composer textarea[data-native-restore="bubble-draft"]{font-size:max(16px,calc(var(--chat-unit,1px)*14))!important}'
    document.head.appendChild(style)
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded',installScanContrast,{once:true})
  } else installScanContrast()
  const doc = crypto.randomUUID()
  const handler = window.webkit.messageHandlers.ace
  // 绑定当前文档，迟到的异步原生结果不得投递给下一页。
  function send(action, id = '', value = '') {
    handler.postMessage({doc, action, id, value})
  }
  // 恢复的标签不是脚本创建窗口，WebKit 会忽略原生 window.close。
  // 只通过已绑定文档通知原生；页签归属、前台和固定页保护由原生再次核验。
  window.close = () => {
    if (window.__tfamilyPageActive) send('close')
  }
  // 只交接会话草稿，不读取任意表单。文档和真实标签身份由原生端绑定。
  window.addEventListener('tfamily:bubble-draft',event => {
    const {action,id,scope,text} = event.detail || {}
    if (action === 'draftClear') return send('draftClear')
    if (!['draftSave','draftRead'].includes(action) || typeof id !== 'string' ||
        typeof scope !== 'string' || typeof text !== 'string' || text.length > 4096 ||
        (!window.__tfamilyPageActive && !(action === 'draftSave' && text === ''))) return
    handler.postMessage({doc,action,id,scope,value:text})
  })
  window.__tfamilyPageActive = false
  window.__nativePaySessionToken = doc
  // 先阻止 WebKit 从新窗口继承前一个 t-family 页面身份，保留同标签正常刷新。
  let inherited = false
  if (window.opener) {
    try {
      const own = sessionStorage.getItem('aceTab')
      inherited = !own || own === window.opener.sessionStorage.getItem('aceTab')
    } catch { inherited = true }
  }
  if (inherited || location.pathname === '/web/session-launch') {
    for (const key of ['token','userInfo']) sessionStorage.removeItem(key)
  }
  if (inherited || !sessionStorage.getItem('aceTab')) sessionStorage.setItem('aceTab',doc)
  sessionStorage.setItem('tfamilyIsolatedTab', '1')
  // 兼容未识别 iOS 的旧网页：只引导普通登录的两个业务键，绝不从共享区恢复身份。
  // 新网页清理旧 localStorage 时不能清掉刚建立的标签会话。其他设置仍由原 Storage 保存。
  const shared = window.localStorage
  if (shared) {
    const identity = key => key === 'token' || key === 'userInfo'
    const isolated = new Proxy(shared, {
      get(store,key) {
        if (key === 'setItem') return (name,value) => {
          if (!identity(name)) return store.setItem(name,value)
          sessionStorage.setItem('tfamilyIsolatedTab','1')
          sessionStorage.setItem(name,value)
        }
        if (key === 'getItem') return name => identity(name) ? null : store.getItem(name)
        if (identity(key)) return undefined
        const value = Reflect.get(store,key,store)
        return typeof value === 'function' ? value.bind(store) : value
      },
      set(store,key,value) {
        if (!identity(key)) return Reflect.set(store,key,value,store)
        isolated.setItem(key,value)
        return true
      }
    })
    Object.defineProperty(window,'localStorage',{value:isolated,configurable:true})
  }
  // 长按底栏“我的”或按外接键盘的 Ctrl 恢复悬浮按钮，不拦截普通点按和滚动。
  let hold, suppressClick = 0
  const mine = 'a[href="/web/mine"]'
  // 长按只恢复浮标，防止系统同时弹出链接预览或松手后切换路由。
  document.addEventListener('contextmenu',event => {
    if (event.target.closest?.(mine)) event.preventDefault()
  },true)
  document.addEventListener('click',event => {
    if (event.target.closest?.(mine) && Date.now() < suppressClick) {
      event.preventDefault()
      event.stopImmediatePropagation()
      suppressClick = 0
    }
  },true)
  function cancelHold() { if (hold) clearTimeout(hold); hold = undefined }
  function reveal() {
    if (window.__tfamilyPageActive && window.__tfamilyFloatingButtonHidden) send('show')
  }
  document.addEventListener('pointerdown',event => {
    cancelHold()
    suppressClick = 0
    if (window.__tfamilyFloatingButtonHidden && event.target.closest?.(mine)) {
      hold = setTimeout(() => { suppressClick = Date.now()+1600; reveal() },600)
    }
  },true)
  for (const name of ['pointerup','pointercancel','pointermove','visibilitychange']) document.addEventListener(name,cancelHold,true)
  let controlAt = null
  document.addEventListener('keydown',event => {
    controlAt = event.isTrusted && event.key === 'Control' && !event.repeat && !event.altKey && !event.shiftKey && !event.metaKey ? Date.now() : null
  },true)
  document.addEventListener('keyup',event => {
    if (event.isTrusted && event.key === 'Control' && controlAt !== null && Date.now()-controlAt < 550 && window.__tfamilyPageActive) send('toggle')
    controlAt = null
  },true)
  window.addEventListener('blur',()=>{ controlAt = null })
  // 每帧最多一次，只返回两条不透明 RGB，透明区域由宿主主题兜底。
  let scheduled = false
  function sampleEdges() {
    if (scheduled || !window.__tfamilyPageActive || !document.elementFromPoint) return
    scheduled = true
    requestAnimationFrame(()=>{
      scheduled = false
      if (!window.__tfamilyPageActive) return
      function color(y) {
        for (let el=document.elementFromPoint(innerWidth/2,y);el;el=el.parentElement) {
          const m = /^rgb\((\d+),\s*(\d+),\s*(\d+)\)$/.exec(getComputedStyle(el).backgroundColor)
          if (m) return m.slice(1)
        }
        return null
      }
      const top = color(1), bottom = color(innerHeight-2)
      if (top && bottom) send('color','',top.concat(bottom).join(','))
    })
  }
  // 仅恢复文档滚动，不持久化表单或登录信息；用户已触摸后不抢位置。
  let touched = false, position
  document.addEventListener('pointerdown',()=>{ touched=true; position=null },true)
  document.addEventListener('scrollend',()=>{
    if (window.__tfamilyPageActive && touched) send('position','',String(Math.max(0,Math.round(window.scrollY))))
  })
  function applyPosition() {
    if (!position || touched || position.path !== location.pathname || !window.__tfamilyPageActive) return
    if (document.documentElement.scrollHeight-innerHeight < position.y) return
    window.scrollTo(0,position.y)
    position = null
  }
  window.addEventListener('resize',sampleEdges)
  // 勿伪造 NativePay：否则现有页面会关闭微信入口并选择 Android SDK。
  window.NativeShellUi = {
    requestAppSettings(id) { send('settings',id) },
    openNotificationSettings() { send('notification') },
    updateTabAccountLabel(name) { send('label','',String(name).slice(0,30)) },
    requestMediaCache(id,clear) { send('cache',id,clear === true) },
    requestSystemBarColorSample() { sampleEdges() }
  }
  window.NativeFloatingButton = {
    requestState(key) { if (key === doc) send('state') },
    show(key) { if (key === doc) send('show') }
  }
  // 导出只传业务编号，媒体保存只传公开资源地址。
  function request(kind) {
    return (key,id,value) => {
      if (key !== doc || !window.__tfamilyPageActive) throw new Error('页面不在前台')
      send(kind,id,value)
    }
  }
  window.NativeOrderExport = {save:request('order'),saveVipRedeem:request('vip'),saveArtistTask:request('artist')}
  window.NativeBubbleImage = {save:request('image'),saveVideo:request('video')}
  // 原生切号只接受当前文档令牌、前台交接页和本次请求号；token 只走进程内桥。
  window.NativeOfficialApp = {
    choose(nonce, requestId, token) {
      if (nonce !== doc || !window.__tfamilyPageActive) throw new Error('页面不在前台')
      if (typeof requestId !== 'string' || !/^[A-Za-z0-9-]{1,100}$/.test(requestId) || typeof token !== 'string') throw new Error('打开参数无效')
      handler.postMessage({doc,action:'officialOpen',id:requestId,nonce,token})
    }
  }
  let check
  // iOS 手动更新由独立清单处理，避免触发 APK 下载。
  window.addEventListener('tfamily:check-app-update', event => {
    event.stopImmediatePropagation()
    if (!window.__tfamilyPageActive) return event.detail?.complete?.('请在当前页面重新检查更新')
    if (check) return event.detail?.complete?.('正在检查更新')
    const id = crypto.randomUUID()
    // WebKit 丢失回调时释放锁，迟到的结果不能覆盖新的检查。
    const timer = setTimeout(() => {
      if (check?.id !== id) return
      const callback = check.complete
      check = undefined
      callback?.('检查更新超时，请重试')
    },11000)
    check = {id, timer, complete:event.detail?.complete}
    send('update',id)
  },true)
  // 活动标记先于事件生效；重复前台通知不会重复触发查单。
  window.aceReceive = (key, event, value) => {
    if (key !== doc) return
    if (event === 'position') { position=value; applyPosition(); return }
    if (event === 'activity') {
      if (window.__tfamilyPageActive !== value.active) {
        window.__tfamilyPageActive = value.active
        if (value.active) { reportLabel(); syncRetryHints(); sampleEdges(); applyPosition() } else controlAt=null
        document.dispatchEvent(new Event('tfamily:page-activity'))
      }
      if (window.__tfamilyFloatingButtonHidden !== value.hidden) {
        window.__tfamilyFloatingButtonHidden = value.hidden
        window.dispatchEvent(new Event('tfamily:floating-button-state'))
      }
    } else if (event === 'update') {
      if (check && value.requestId === check.id) {
        clearTimeout(check.timer)
        const callback = check.complete
        check = undefined
        callback?.(value.message)
      }
    } else {
      window.dispatchEvent(new CustomEvent(event,{detail:value}))
    }
  }
  // 仅在本页读取既有同源导出结果，不把会话交给原生下载器。
  let exportJob
  window.aceChunk = async (key, id, path, mime, offset) => {
    if (key !== doc || !window.__tfamilyPageActive || !(location.pathname === '/sjz' || location.pathname.startsWith('/sjz/'))) throw Error('非活动页面')
    if (offset === 0) {
      if (!/^\/sjz-api\/(?:managed-orders\/exports\/[1-9]\d{0,18}\/download|(?:artist-tasks|tasks\/vip-redeem)\/[1-9]\d{0,18}\/export)$/.test(path)) throw Error('导出地址无效')
      exportJob = undefined
      const response = await fetch(path,{credentials:'same-origin',mode:'same-origin',redirect:'error',cache:'no-store',headers:{Accept:mime},signal:AbortSignal.timeout(60000)})
      const size = Number(response.headers.get('Content-Length'))
      const hash = response.headers.get('X-File-SHA256')
      if (response.status !== 200 || !Number.isSafeInteger(size) || size < 1 || size > 67108864 ||
          response.headers.get('Content-Type')?.split(';')[0].toLowerCase() !== mime || !/^[a-f0-9]{64}$/i.test(hash)) throw Error('导出响应无效')
      const reader = response.body.getReader()
      const chunks = []
      let length = 0
      try {
        while (true) {
          const {value,done} = await reader.read()
          if (done) break
          length += value.byteLength
          if (length > size) throw Error('导出响应超长')
          chunks.push(value)
        }
      } finally { await reader.cancel().catch(()=>{}) }
      if (length !== size) throw Error('导出响应不完整')
      exportJob = {id,blob:new Blob(chunks),size,hash}
    }
    if (exportJob?.id !== id || offset >= exportJob.size || offset < 0) throw Error('请求已过期')
    const {size,hash,blob} = exportJob
    const part = new Uint8Array(await blob.slice(offset,offset+262144).arrayBuffer())
    if (offset+part.length === size) exportJob = undefined
    let bytes = ''
    for(let i=0;i<part.length;i+=8192) bytes += String.fromCharCode(...part.subarray(i,i+8192))
    return {size,hash,chunk:btoa(bytes)}
  }
  window.addEventListener('pagehide', () => { exportJob = undefined })
  // 只交还可见的支付说明层；沿用其 Escape 关闭逻辑，不模拟按钮点击。
  const helpSelector = '.payment-help-mask > .payment-help-dialog[role="dialog"]'
  document.addEventListener('tfamily:back',event=>{
    if (!window.__tfamilyPageActive || event.defaultPrevented) return
    const dialog = document.querySelector(helpSelector)
    if (!dialog?.getClientRects().length) return
    event.preventDefault()
    event.stopImmediatePropagation()
    dialog.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))
  }, true)
  // 给缺少 iOS 壳说明的旧版弹窗补一条提示，不更改下单页或支付渠道。
  function syncPaymentHelp() {
    const list = document.querySelector(helpSelector)?.querySelector('.payment-help-content')
    if (!list || list.querySelector('[data-ace-ios-note]') ||
        Array.from(list.querySelectorAll('header')).some(h=>/iOS.*ACE/i.test(h.textContent))) return
    const info = document.createElement('aside')
    info.setAttribute('data-ace-ios-note','')
    info.style.cssText = 'grid-column:1/-1;font-size:14px;line-height:1.6;color:#20463c;padding:10px;background:#edf6f3;border-radius:10px'
    info.textContent = 'iOS · ACE 高会助手使用支付宝 SDK。若未自动返回，请手动切回原标签，等待核对订单状态。结果未确认前请勿重复支付。'
    list.prepend(info)
  }
  // 兼容旧版页面：只撤下失去付款入口的重试文案，不改状态、按钮或订单数据。
  function syncRetryHints() {
    syncPaymentHelp()
    const hints = document.querySelectorAll('.task-payment-action > .payment-status-hint, .payment-page > .payment-progress')
    for (const hint of hints) {
      const row = hint.parentElement
      const retry = /^(订单未支付|支付已取消|尚未发送付款)，可点击支付重试$/.test(hint.textContent.trim())
      const unavailable = retry && (row.matches('.task-payment-action')
        ? !row.querySelector('.alipay-payment:not(:disabled)')
        : !!row.querySelector('.expired-tip') || !row.querySelector('.pay-button:not(:disabled)'))
      if (unavailable && !hint.hidden) {
        hint.setAttribute('data-ace-stale-retry','')
        hint.hidden = true
      } else if (!unavailable && hint.hasAttribute('data-ace-stale-retry')) {
        hint.hidden = false
        hint.removeAttribute('data-ace-stale-retry')
      }
    }
  }
  // 仅传昵称，避免账号、手机号或邮箱出现在原生标签和日志中。
  let previousLabel
  function reportLabel() {
    let label=''
    try {
      const user = JSON.parse(sessionStorage.getItem('userInfo') || '{}')
      const suffix = String(user?.userId ?? user?.id ?? '').match(/\d{4}$/)?.[0]
      label = String(user?.nickName || user?.nickname || '').trim().replace(/\d{7,}/g,'••••').slice(0,30)
      if (!label && suffix) label = '账号 ····' + suffix
    } catch {}
    if (label !== previousLabel) {
      previousLabel = label
      window.NativeShellUi.updateTabAccountLabel(label)
    }
  }
  // 路由变化时首帧就留出菜单位置，不依赖图表或请求结果；离开趋势时还原。
  function syncTrendTitle() {
    if (!document.documentElement) return
    const trend = /^\/sjz\/high-member-data\/(artists|dynamics)\/[1-9]\d{0,18}\/?$/.test(location.pathname)
    document.documentElement.toggleAttribute('data-ace-trend',trend)
  }
  // 首次出现可见内容才结束空白检测；被遮挡的后台标签切回后重新确认。
  let painted = false
  function firstContent() {
    syncTrendTitle()
    if (painted || !document.body || !window.__tfamilyPageActive) return
    const app = document.getElementById('app') || document.body
    if (!app.childElementCount || !(app.innerText?.trim() || app.querySelector('img,video,canvas,svg,input'))) return
    painted = true
    sampleEdges()
    send('painted')
  }
  window.aceReady = () => {
    send('ready')
    previousLabel = undefined
    reportLabel()
    if (painted) send('painted')
    else firstContent()
  }
  document.addEventListener('tfamily:page-activity',firstContent)
  document.addEventListener('DOMContentLoaded',firstContent)
  if (typeof MutationObserver !== 'undefined') {
    let pending = false
    new MutationObserver(records => {
      if (pending || !window.__tfamilyPageActive) return
      if (records && !records.some(r => r.type === 'childList' ||
        (r.type === 'attributes' && r.target.closest('.task-payment-action, .payment-page')) ||
        (r.type === 'characterData' && r.target.parentElement?.matches('.payment-status-hint, .payment-progress')))) return
      syncTrendTitle()
      pending = true
      requestAnimationFrame(() => {
        pending = false
        if (window.__tfamilyPageActive) { reportLabel(); syncRetryHints(); firstContent(); applyPosition() }
      })
    }).observe(document,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:['disabled']})
  }
  window.addEventListener('pageshow', window.aceReady)
  send('ready')
})()
