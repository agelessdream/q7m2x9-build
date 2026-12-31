import {readFileSync} from 'node:fs'
import {runInNewContext} from 'node:vm'
import {test} from 'node:test'
import assert from 'node:assert/strict'
import {createHash,webcrypto} from 'node:crypto'
const source = readFileSync('App/Bridge.js','utf8')
// 每个测试使用独立窗口、独立会话、内存事件总线，不访问业务服务。
function fixture(path='/sjz/tasks',nested=false,fetch=()=>{throw Error('unexpected request')},hints=[],help=null) {
  let change=()=>{}
  const messages=[], events=[], storage=new Map([['token','mock'],['userInfo','mock']])
  const window = Object.assign(new EventTarget(),{opener:{},webkit:{messageHandlers:{ace:{postMessage:m=>messages.push(m)}}}})
  window.top=nested?{}:window
  const document = Object.assign(new EventTarget(),{readyState:'loading',querySelectorAll:()=>hints,querySelector:()=>help})
  document.addEventListener('tfamily:page-activity',e=>events.push(e.type))
  runInNewContext(source,{window,MutationObserver:class { constructor(callback){change=callback} observe(){} },requestAnimationFrame:callback=>callback(),document,KeyboardEvent:class extends Event {constructor(type,options){super(type,options);this.key=options.key}},crypto:webcrypto,
    location:new URL(path,'https://tfamily.sdfj.org'),sessionStorage:{removeItem:k=>storage.delete(k),setItem:(k,v)=>storage.set(k,v),getItem:k=>storage.get(k)},
    CustomEvent,Event,btoa,fetch,AbortSignal,Blob,setTimeout,clearTimeout})
  const doc=messages[0]?.doc
  const active = (on,key=doc)=>window.aceReceive(key,'activity',{active:on,hidden:false})
  return {window,messages,events,storage,doc,active,change,document}
}
test('邮箱、子框架、非业务页面和伪造域名没有原生桥',()=>{
  for(const f of [fixture('https://mail.sdfj.org'),fixture('/web/',true),fixture('/sjz-api/x'),fixture('https://tfamily.sdfj.org.invalid/web/')]){
    assert.equal(f.messages.length,0); assert.equal(f.window.NativeShellUi,undefined)
  }
})
test('不继承新窗口身份，不冒充 Android 支付 SDK',()=>{
  const f=fixture('/web/session-launch')
  assert.equal(f.storage.has('token'),false);assert.equal(f.storage.has('userInfo'),false)
  assert.equal(f.storage.get('tfamilyIsolatedTab'),'1');assert.equal(f.window.NativePay,undefined)
})
test('甲乙文档及连续前台事件隔离',()=>{
  const a=fixture(),b=fixture()
  a.active(true,b.doc);assert.equal(a.events.length,0)
  a.active(true);a.active(true);a.active(false);a.active(false);a.active(true)
  assert.equal(a.events.length,3);assert.equal(b.events.length,0)
  assert.throws(()=>b.window.NativeOrderExport.save(b.doc,'1','1'))
  assert.throws(()=>a.window.NativeBubbleImage.save(b.doc,'2','x'))
  a.window.NativeOrderExport.saveVipRedeem(a.doc,'3','4')
  assert.equal(a.messages.at(-1).action,'vip')
})
test('原文档回调只抵达自己的事件监听器',()=>{
  const a=fixture(),b=fixture()
  let count=0
  a.window.addEventListener('native-order-export-result',()=>count++)
  a.window.aceReceive(b.doc,'native-order-export-result',{})
  assert.equal(count,0);a.window.aceReceive(a.doc,'native-order-export-result',{})
  assert.equal(count,1)
})
test('iOS 更新请求等待对应编号，重复响应只完成一次',()=>{
  const f=fixture(),results=[];f.active(true)
  f.window.dispatchEvent(new CustomEvent('tfamily:check-app-update',{detail:{complete:r=>results.push(r)}}))
  for(const id of ['wrong',f.messages.at(-1).id,f.messages.at(-1).id])f.window.aceReceive(f.doc,'update',{requestId:id,message:'done'})
  assert.deepEqual(results,['done'])
})
test('限定同源导出、分片和长度验证',async()=>{
  const data=Buffer.alloc(270000,17), hash=createHash('sha256').update(data).digest('hex')
  const path='/sjz-api/artist-tasks/12/export'
  let length=data.length
  const f=fixture('/sjz/tasks',false,(url,opt)=>{
    assert.equal(opt.credentials,'same-origin');assert.equal(opt.redirect,'error');assert.equal(url,path)
    return new Response(data,{headers:{'Content-Length':String(length),'Content-Type':'text/csv; charset=utf-8','X-File-SHA256':hash}})
  })
  f.active(true)
  const part=(p=path,i=0)=>f.window.aceChunk(f.doc,'id',p,'text/csv',i)
  const a=await part(),b=await part(path,262144)
  assert.equal(a.hash,hash);assert.deepEqual(Buffer.concat([a,b].map(x=>Buffer.from(x.chunk,'base64'))),data)
  await assert.rejects(part('https://example.org'))
  length--;await assert.rejects(part())
  length+=2;await assert.rejects(part())
  f.active(false);await assert.rejects(part())
})

test('后台更新不会遗留请求锁，重复前台点击只发一次',()=>{
  const f=fixture(),results=[]
  const ask=()=>f.window.dispatchEvent(new CustomEvent('tfamily:check-app-update',{detail:{complete:r=>results.push(r)}}))
  ask()
  assert.equal(f.messages.filter(m=>m.action==='update').length,0)
  f.active(true);ask();ask()
  const jobs=f.messages.filter(m=>m.action==='update')
  assert.equal(jobs.length,1)
  f.window.aceReceive(f.doc,'update',{requestId:jobs[0].id,message:'done'})
  assert.deepEqual(results,['请在当前页面重新检查更新','正在检查更新','done'])
})
test('悬浮按钮与媒体、导出回调按当前文档分发',()=>{
  const f=fixture(),g=fixture()
  f.active(true)
  const before=f.messages.length
  f.window.NativeFloatingButton.show(g.doc)
  assert.equal(f.messages.length,before)
  f.window.NativeFloatingButton.show(f.doc)
  assert.equal(f.messages.at(-1).action,'show')
  f.window.NativeBubbleImage.saveVideo(f.doc,'video1','https://example.org/sample.mp4')
  assert.equal(f.messages.at(-1).action,'video')
  f.active(false)
  assert.throws(()=>f.window.NativeOrderExport.saveArtistTask(f.doc,'a','2'))
  assert.throws(()=>f.window.NativeBubbleImage.save(f.doc,'b','test'))
})

// 同一节点重用时，不能误隐藏核验消息、取消结果或下一轮有效的重试提示。
test('失效入口撤下重试文案，保留核验反馈，不点按钮不发请求',()=>{
  for(const batch of [true,false]) {
    let enabled=true, expired=false
    const attrs = new Set()
    const hint={hidden:false,textContent:'订单未支付，可点击支付重试',
      setAttribute:k=>attrs.add(k),removeAttribute:k=>attrs.delete(k),hasAttribute:k=>attrs.has(k),
      parentElement:{matches:()=>batch,querySelector:key=>key==='.expired-tip'?expired:enabled}}
    const f=fixture('/sjz/tasks',false,undefined,[hint])
    f.active(true)
    assert.equal(hint.hidden,false)
    enabled=false
    f.change()
    assert.equal(hint.hidden,true)
    hint.textContent='支付结果待确认'
    f.change()
    assert.equal(hint.hidden,false)
    hint.textContent='尚未发送付款，可点击支付重试'
    f.change()
    assert.equal(hint.hidden,true)
    enabled=true
    f.change()
    assert.equal(hint.hidden,false)
    if (!batch) { expired=true; f.change(); assert.equal(hint.hidden,true) }
    assert.ok(f.messages.every(m=>['label','ready'].includes(m.action)))
  }
})

// 只在显示支付说明时拦截返回，不替其他页面消费导航，也不合成付款点击。
test('支付说明优先处理壳返回，隐藏或无弹窗允许正常导航',()=>{
  let closed=0, visible=true
  const help={getClientRects:()=>visible?[{}]:[],dispatchEvent:e=>{
    assert.equal(e.type,'keydown');assert.equal(e.key,'Escape');closed++
  },querySelector:()=>null}
  const f=fixture('/sjz/tasks',false,undefined,[],help)
  const back=()=>f.document.dispatchEvent(new Event('tfamily:back',{cancelable:true}))
  assert.equal(back(),true)
  f.active(true);assert.equal(back(),false);assert.equal(closed,1)
  visible=false;assert.equal(back(),true);assert.equal(closed,1)
  const other=fixture();other.active(true)
  assert.equal(other.document.dispatchEvent(new Event('tfamily:back',{cancelable:true})),true)
})

test('数据组根路径能够导出，媒体页不能读取数据组文件',async()=>{
  const path='/sjz-api/artist-tasks/12/export'
  let calls=0
  const mock=()=>{calls++;return new Response('abc',{headers:{'Content-Length':'3','Content-Type':'text/csv','X-File-SHA256':createHash('sha256').update('abc').digest('hex')}})}
  for (const page of ['/sjz','/sjz/','/sjz/tasks']) {
    const f=fixture(page,false,mock);f.active(true)
    assert.equal((await f.window.aceChunk(f.doc,'r',path,'text/csv',0)).size,3)
  }
  const f=fixture('/web/',false,mock);f.active(true)
  await assert.rejects(f.window.aceChunk(f.doc,'r',path,'text/csv',0))
  assert.equal(calls,3)
})

test('旧扫码页面结果区修正对比度，不改相机预览或其他页面',()=>{
  const f=fixture('/web/mine/bindings/scan')
  const styles=[]
  Object.assign(f.document,{head:{appendChild:node=>styles.push(node)},getElementById:id=>styles.find(s=>s.id===id),createElement:tag=>({tag})})
  f.document.dispatchEvent(new Event('DOMContentLoaded'))
  f.document.dispatchEvent(new Event('DOMContentLoaded'))
  assert.equal(styles.length,1)
  assert.equal(styles[0].tag,'style')
  assert.ok(styles[0].textContent.includes('input[type=date]'))
  assert.ok(styles[0].textContent.includes('.trend-title'))
  assert.ok(styles[0].textContent.includes('html[data-ace-trend]'))
  for(const path of ['/sjz/high-member-data/artists/1','/sjz/high-member-data/dynamics/2','/sjz/tasks','/web/home']) {
    const page=fixture(path)
    const attrs=new Map()
    page.document.documentElement={toggleAttribute:(name,on)=>attrs.set(name,on)}
    page.window.aceReady()
    assert.equal(attrs.get('data-ace-trend'),path.includes('/high-member-data/'))
  }
  assert.ok(styles[0].textContent.startsWith('.binding-scan.result:has(> .result-card){background-color:#fff;color:#333}.sjz-app-download[aria-label="下载 ACE 高会助手"]{display:none!important}a[href="/web/mine"],a[href="/web/mine"] *{-webkit-touch-callout:none}'))
})

// 同源两个标签共享偏好，但旧网页登录、子窗口、刷新以及退出均不得串号。
test('旧网页登录按标签隔离，新网页清理旧键不注销当前标签',()=>{
  const store = () => {
    const values = new Map()
    return {setItem:(k,v)=>values.set(k,v),removeItem:k=>values.delete(k),getItem:k=>values.get(k)??null}
  }
  const shared=store(),a=store(),b=store()
  function open(sessionStorage,opener=null) {
    const window=Object.assign(new EventTarget(),{opener,sessionStorage,localStorage:shared,webkit:{messageHandlers:{ace:{postMessage(){}}}}})
    window.top=window
    runInNewContext(source,{window,sessionStorage,document:Object.assign(new EventTarget(),{readyState:'loading'}),crypto:webcrypto,location:new URL('https://tfamily.sdfj.org/web/home')})
    return window
  }
  const first=open(a),second=open(b)
  for (const [page,name] of [[first,'A'],[second,'B']]) {
    page.sessionStorage.removeItem('tfamilyIsolatedTab')
    page.localStorage.setItem('token',name)
    page.localStorage.setItem('userInfo',name)
    page.localStorage.removeItem('token')
    assert.equal(page.sessionStorage.getItem('tfamilyIsolatedTab'),'1')
    assert.equal(shared.getItem('token'),null)
    assert.equal(shared.getItem('userInfo'),null)
  }
  first.localStorage.setItem('theme','blue')
  assert.equal(second.localStorage.getItem('theme'),'blue')
  assert.equal(open(a).sessionStorage.getItem('token'),'A')
  const child=store()
  for(const key of ['token','userInfo','aceTab'])child.setItem(key,a.getItem(key))
  assert.equal(open(child,first).sessionStorage.getItem('token'),null)
  open(child,first).localStorage.setItem('token','child')
  assert.equal(open(child,first).sessionStorage.getItem('token'),'child')
  b.removeItem('token')
  assert.equal(a.getItem('token'),'A')
  assert.equal(open(b).sessionStorage.getItem('token'),null)
})

// 只在首次冷开只读趋势时恢复。失权导航、用户接管、未完成榜单均不得触发重放。
test('趋势先进入同来源榜单，只有成功完成且没有用户接管才继续一次',()=>{
  function open(path,fail=false) {
    const loc = new URL(path,'https://tfamily.sdfj.org')
    const history={state:null,replaceState(state,_,url){this.state=state;loc.href=new URL(url,loc).href},pushState(...args){this.replaceState(...args)}}
    const window=Object.assign(new EventTarget(),{history,webkit:{messageHandlers:{ace:{postMessage(){}}}}})
    window.top=window
    const document=Object.assign(new EventTarget(),{readyState:'loading',querySelector:()=>({querySelector:n=>n==='.sjz-alert'?fail:true})})
    let stops=0,go
    runInNewContext(source,{window,location:loc,document,URLSearchParams,crypto:webcrypto,
      sessionStorage:{getItem(){},setItem(){}},Event,PopStateEvent:class extends Event{},
      setTimeout:()=>0,clearTimeout(){},MutationObserver:class{constructor(fn){go??=fn}observe(){}disconnect(){stops++}}})
    document.readyState='complete'
    window.__tfamilyPageActive=true
    history.state={current:loc.pathname+loc.search,position:2}
    return {loc,history,document,go,stops:()=>stops}
  }
  const root='/sjz/high-member-data', url=root+'/artists/1?source=QIANDAO&metric=COLLECT'
  const a=open(url)
  assert.equal(a.loc.pathname+a.loc.search,root+'?source=QIANDAO')
  a.go(); a.go()
  assert.equal(a.loc.pathname+a.loc.search,url)
  assert.equal(a.history.state.position,3)
  assert.equal(a.stops(),1)
  const b=open(url)
  b.document.dispatchEvent(new Event('pointerdown'));b.go()
  assert.equal(b.loc.pathname,root)
  const c=open(root+'/dynamics/2',true)
  c.go()
  assert.equal(c.loc.pathname,root)
  for(const path of [url+'&metric=VIEW',url+'&extra=1',root+'/dynamics/0',root+'/artists/1/pay','/sjz/payment-launch']){
    const d=open(path)
    assert.equal(d.loc.pathname+d.loc.search,path)
  }
})
test('草稿读取只允许活动文档，后台只允许丢弃已确认的草稿',()=>{
  const f=fixture('/web/bubble/chat/15?chatId=sample')
  const dispatch=(action,text='')=>f.window.dispatchEvent(new CustomEvent('tfamily:bubble-draft',{detail:{action,id:'a',scope:'1:15:sample',text}}))
  const count=()=>f.messages.filter(m=>m.action.startsWith('draft')).length
  dispatch('draftRead'); dispatch('draftSave','old'); assert.equal(count(),0)
  f.active(true);dispatch('draftRead');dispatch('draftSave','草稿');assert.equal(count(),2)
  assert.equal(f.messages.at(-1).doc,f.doc)
  f.active(false);dispatch('draftSave','迟到');dispatch('draftSave')
  assert.equal(count(),3)
  dispatch('draftClear');assert.equal(count(),4)
})

test('支付返回和用户再次发起后的返回各激活原文档一次，不触发新桥请求',()=>{
  const f=fixture('/sjz/batch-orders'), old=fixture()
  f.active(true)
  const initial=f.messages.length
  let reviews=0
  f.document.addEventListener('tfamily:page-activity',()=>{
    if (f.window.__tfamilyPageActive) reviews++
  })
  for (const attempt of [1,2]) {
    f.active(false);f.active(false)
    f.active(true,old.doc)
    assert.equal(reviews,attempt-1)
    f.active(true);f.active(true)
    assert.equal(reviews,attempt)
    assert.equal(f.messages.length,initial)
  }
})

test('iOS 官方切号桥只接收前台当前文档的请求，token 仅走进程内消息',()=>{
  const f=fixture('/web/session-launch'), other=fixture('/web/session-launch')
  assert.equal(typeof f.window.NativeOfficialApp.choose,'function')
  const token='eyJhbGciOiJIUzI1NiJ9.bridge-only-fixture.signature'
  const id='7E4C283A-47D7-4EEA-A6D4-2293CA17F682'
  f.active(true)
  const before=f.messages.length
  assert.throws(()=>f.window.NativeOfficialApp.choose(other.doc,id,token))
  f.active(false)
  assert.throws(()=>f.window.NativeOfficialApp.choose(f.doc,id,token))
  f.active(true)
  for(const bad of ['', '../x', 'space id', 'x'.repeat(101), null]) assert.throws(()=>f.window.NativeOfficialApp.choose(f.doc,bad,token))
  assert.throws(()=>f.window.NativeOfficialApp.choose(f.doc,id,{token}))
  assert.equal(f.messages.length,before)
  f.window.NativeOfficialApp.choose(f.doc,id,token)
  const message=f.messages.at(-1)
  assert.equal(message.doc,f.doc);assert.equal(message.action,'officialOpen');assert.equal(message.id,id)
  assert.equal(message.nonce,f.doc);assert.equal(message.token,token)
})

test('官方切号结果只投递给发起文档，迟到文档不能消费',()=>{
  const a=fixture('/web/session-launch'), b=fixture('/web/session-launch'), results=[]
  a.active(true)
  a.window.addEventListener('tfamily:official-open-result',event=>results.push(event.detail))
  const result={requestId:'request-1',status:'official',message:''}
  a.window.aceReceive(b.doc,'tfamily:official-open-result',result)
  assert.equal(results.length,0)
  a.window.aceReceive(a.doc,'tfamily:official-open-result',result)
  assert.deepEqual(results,[result])
})

// 冷开后的旧标签没有 opener，不依赖 WebKit 的脚本创建窗口标记。
test('关闭恢复标签只交给当前活动文档',()=>{
  const f=fixture('/web/session-launch')
  f.window.opener=null
  f.window.close()
  assert.equal(f.messages.filter(m=>m.action==='close').length,0)
  f.active(true)
  f.window.close()
  assert.equal(f.messages.at(-1).action,'close')
  assert.equal(f.messages.at(-1).doc,f.doc)
  f.active(false)
  f.window.close()
  assert.equal(f.messages.filter(m=>m.action==='close').length,1)
})
