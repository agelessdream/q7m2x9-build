import Foundation

/// 在桌面 Swift 上执行与应用相同的导航、状态机和恢复逻辑。
var checks = 0
func check(_ pass: Bool, _ line: Int = #line) {
    precondition(pass, "failed at \(line)")
    checks += 1
}
func link(_ text: String) -> URL { URL(string:text)! }
check(Site.bridge(Site.home))
check(Site.bridge(Site.family))
check(Site.familyPage(Site.family) && !Site.groupPage(Site.family))
check(Site.groupPage(Site.home) && !Site.familyPage(Site.home))
for suffix in ["/web","/web/","/web/mine/bindings/scan","/web?x=1"] {
    check(Site.familyPage(link("https://tfamily.sdfj.org"+suffix)))
}
for suffix in ["/sjz","/sjz/","/sjz/tasks","/sjz?x=1"] {
    check(Site.groupPage(link("https://tfamily.sdfj.org"+suffix)))
}
for bad in ["https://mail.sdfj.org/web","https://mail.sdfj.org/sjz/","https://tfamily.sdfj.org/","https://tfamily.sdfj.org/sjz-api/x","https://tfamily.sdfj.org/web-other","http://tfamily.sdfj.org/web"] {
    check(!Site.groupPage(link(bad)) && !Site.familyPage(link(bad)))
}
check(Site.allowed(Site.mail) && !Site.bridge(Site.mail))
let inlineMail = link("about:srcdoc")
for host in ["mail.sdfj.org","mail.t-family.win"] {
    let inbox = link("https://" + host + "/inbox")
    check(Site.mailBodyFrame(inlineMail, page:inbox, mainFrame:false))
    check(!Site.mailBodyFrame(inlineMail, page:inbox, mainFrame:true))
    check(!Site.mailBodyFrame(inlineMail, page:inbox, mainFrame:nil))
    check(!Site.mailBodyFrame(link("about:srcdoc?url=x"), page:inbox, mainFrame:false))
    check(!Site.bridge(inbox))
}
let groupInbox = link("https://tfamily.sdfj.org/sjz/mail/messages")
check(Site.mailBodyFrame(inlineMail, page:groupInbox, mainFrame:false))
check(!Site.mailBodyFrame(inlineMail, page:groupInbox, mainFrame:true))
check(!Site.mailBodyFrame(inlineMail, page:groupInbox, mainFrame:nil))
check(!Site.mailBodyFrame(link("about:srcdoc?url=x"), page:groupInbox, mainFrame:false))
for invalid in ["https://tfamily.sdfj.org/inbox","https://mail.sdfj.org/login","http://mail.sdfj.org/inbox","https://mail.sdfj.org.invalid/inbox","https://mail.sdfj.org:8443/inbox","https://x@mail.sdfj.org/inbox"] {
    check(!Site.mailBodyFrame(inlineMail, page:link(invalid), mainFrame:false))
}
for invalid in ["https://tfamily.sdfj.org/sjz/mail","https://tfamily.sdfj.org/sjz/mail/messages/other","https://tfamily.sdfj.org/sjz/tasks","http://tfamily.sdfj.org/sjz/mail/messages","https://tfamily.sdfj.org:8443/sjz/mail/messages","https://x@tfamily.sdfj.org/sjz/mail/messages"] {
    check(!Site.mailBodyFrame(inlineMail, page:link(invalid), mainFrame:false))
}
check(!Site.mailBodyFrame(inlineMail, page:nil, mainFrame:false))
check(!Site.allowed(inlineMail) && !Site.bridge(inlineMail))
for bad in ["https://tfamily.sdfj.org.example.com/web/","http://tfamily.sdfj.org/web/","https://a@tfamily.sdfj.org/web/","https://tfamily.sdfj.org:9999/web/","https://tfamily.sdfj.org/sjz-api/users","file:///private","javascript:void(0)"] {
    check(!Site.bridge(link(bad)))
}
// 非相邻打开者、关闭后台和中间层，以及冷启动恢复。
let artistURL = "https://tfamily.sdfj.org/sjz/high-member-data/artists/12"
let trendURL = artistURL + "?source=QIANDAO&metric=COLLECT&at=2026-12-25T00:00:00"
check(Site.bookmark(link(trendURL+"&unrelated=1#ignored"),fixed:true).absoluteString == trendURL)
check(Site.bookmark(link(artistURL+"?source=other&at=abc&metric=bad"),fixed:true).absoluteString == artistURL)
check(Site.bookmark(link(artistURL+"?metric=VIEW&metric=LIKE"),fixed:true).absoluteString == artistURL)
let desk = "https://tfamily.sdfj.org/sjz/batch-orders"
check(Site.bookmark(link(desk+"?taskId=42&private=drop#ignored"),fixed:true).absoluteString == desk+"?taskId=42")
for bad in ["0","-1","%2F","002","1&taskId=2","9007199254740992"] {
    check(Site.bookmark(link(desk+"?taskId="+bad),fixed:true).absoluteString == desk)
}
var tree = Tabs()
check(tree.append(Site.family))
check(tree.append(Site.mail))
tree.selected = 1
check(tree.append(Site.family))
tree = Tabs.restore(try JSONEncoder().encode(tree))
check(tree.close(3) && tree.selected == 1)
check(tree.append(Site.family) && tree.close(1) && tree.selected == 2)
check(tree.close(2) && tree.selected == 0)
for path in ["/sjz/batch-orders","/sjz/mail/mailboxes","/sjz/mail/messages","/sjz/high-member-data/artists/42","/sjz/high-member-data/dynamics/15"] {
    let url = link("https://tfamily.sdfj.org"+path+"?secret=ignored#ignored")
    check(Site.bookmark(url,fixed:true).absoluteString == "https://tfamily.sdfj.org"+path)
}
check(Site.bookmark(link("https://tfamily.sdfj.org/sjz/high-member-data/artists/0/pay"),fixed:true) == Site.home)
var tabs = Tabs()
check(tabs.selected == 0 && tabs.items.count == 1)
check(!tabs.close(0))
for _ in 1...7 { check(tabs.append(Site.family)) }
check(!tabs.append(Site.mail))
let last = tabs.items.last!.id
check(tabs.close(2) && tabs.items[tabs.selected].id == last)
check(tabs.close(tabs.selected) && tabs.selected == 5)
tabs.items[0].url = Site.mail
tabs.items[1].url = link("https://tfamily.sdfj.org/web/session-launch?accountId=1")
tabs.items[2].url = link("https://tfamily.sdfj.org/web/mine/orders?private=1")
tabs.items[3].url = link("https://tfamily.sdfj.org/web/mine/orders/pay")
let clean = Tabs.restore(try JSONEncoder().encode(tabs))
check(clean.items[0].url == Site.home)
check(clean.items[1].url == Site.family)
check(clean.items[2].url.query == nil)
check(clean.items[3].url == Site.family)
check(clean.selected == 5)
tabs.selected = -1
check(Tabs.restore(try JSONEncoder().encode(tabs)).items.count == 1)
check(Tabs.restore(Data()).items.count == 1)
let ali = "alipays://platformapi/startapp?appId=20000125&orderSuffix=fixture"
let sampleApp = "wx" + String(repeating: "T", count: 16)
let wx = "weixin://app/\(sampleApp)/pay/?nonceStr=a&package=Sign%3DWXPay&partnerId=1&prepayId=b&timeStamp=1700000000&sign=sample&signType=SHA1"
check(Site.payment(link(ali)))
check(Site.payment(link(wx)))
for bad in [ali+"&redirect=https://example.org",wx+"&sign=b",ali+"#x",ali.replacingOccurrences(of:"20000125",with:"1"),wx.replacingOccurrences(of:"/pay/",with:"/foo/"),"ace://success"] {
    check(!Site.payment(link(bad)))
}
var flight = Handoff()
let a = Origin(tab:UUID(),doc:"a",id:"1"), b = Origin(tab:UUID(),doc:"b",id:"2")
check(flight.begin(a))
check(!flight.begin(a) && !flight.begin(b))
check(flight.resume() == nil)
flight.leave()
check(flight.resume() == a)
check(flight.resume() == nil)
check(flight.begin(b))
flight.cancel(a)
check(flight.origin == b)
flight.cancel(b)
check(flight.origin == nil)
// 同一标签、同一文档上的重新发起有独立编号，旧取消或重复前台信号不得消费新请求。
let retryOrigin = Origin(tab:a.tab,doc:a.doc,id:"retry")
check(flight.begin(a))
flight.leave()
flight.cancel(a)
check(flight.resume() == nil)
check(flight.begin(retryOrigin))
flight.cancel(a)
check(!flight.begin(b))
check(flight.resume() == nil)
flight.leave()
flight.leave()
check(flight.resume() == retryOrigin)
check(flight.resume() == nil)
check(flight.begin(a))
flight.cancel(Origin(tab:a.tab,doc:"reloaded",id:a.id))
check(flight.origin == a)
flight.cancel(a)
check(flight.origin == nil)
for type in ["order","vip","artist"] {
    check(Site.exportPath(type,"12") != nil)
    for bad in ["0","-1","1/../../","12?other","12.5","12345678901234567890"] { check(Site.exportPath(type,bad) == nil) }
}
check(Site.exportPath("other","1") == nil)
for (address,ok) in [("https://static.sdfj.org/ios/ACE.ipa",true),("https://example.org/ios/ACE.ipa",false),("https://static.sdfj.org/ios/ACE.apk",false),("https://static.sdfj.org/ios/ACE.ipa?a=b",false)] {
    check(ReleaseInfo(version:"1.2.0",sha256:String(repeating:"a",count:64),url:link(address)).valid == ok)
}
let rawOrder = "method=alipay.trade.app.pay&biz_content=%7B%22x%22%3A1%7D&sign=abc%2B%2F%3D+xyz=="
var original = URLComponents(string:"alipays://platformapi/startapp")!
original.queryItems = [URLQueryItem(name:"appId",value:"20000125"),URLQueryItem(name:"orderSuffix",value:rawOrder)]
check(Site.alipayOrder(original.url!) == rawOrder)
check(Site.alipayOrder(link(ali)) == nil && Site.alipayOrder(link(wx)) == nil)
for bad in ["","sign=bad","method=alipay.trade.app.pay&sign=",rawOrder+"&sign=again",rawOrder+"\n",rawOrder+String(repeating:"a",count:32768),rawOrder.replacingOccurrences(of:".pay",with:".refund")] {
    check(!Site.validOrder(bad))
}
check(Site.isCallback(link("acehighmemberiospay://safepay/?example")))
for bad in ["acehighmemberiospay://safepay.example.org","https://safepay/","acehighmemberiospay://user@safepay/"] {
    check(!Site.isCallback(link(bad)))
}
let room = link("https://tfamily.sdfj.org/web/bubble/chat/15?chatId=abc&meUserId=1")
check(BubbleDrafts.valid("1:15:abc",room))
for other in ["2:15:abc","1:16:abc","1:15:xyz","1:15:../"] { check(!BubbleDrafts.valid(other,room)) }
check(!BubbleDrafts.valid("1:15:abc",link(room.absoluteString+"&chatId=abc")))
check(!BubbleDrafts.valid("1:15:abc",Site.family))
let vault = BubbleDrafts(directory:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
let tabA = UUID(), tabB = UUID(), time = Date()
vault.save(tabA,"1:15:a","未发送",now:time)
check(vault.read(tabA,"1:15:a",now:time) == "未发送")
check(vault.read(tabB,"1:15:a").isEmpty && vault.read(tabA,"2:15:a").isEmpty)
check(vault.read(tabA,"1:15:a",now:time.addingTimeInterval(86400)).isEmpty)
vault.save(tabA,"1:15:a","")
check(vault.read(tabA,"1:15:a").isEmpty)
vault.save(tabB,"1:15:a","草稿")
vault.prune([tabA])
check(vault.read(tabB,"1:15:a").isEmpty)
try? FileManager.default.removeItem(at:vault.directory)
// 只有原地址完全等于书签时保留位置，越界和敏感链接降级。
var scrollTabs = Tabs()
for (path,y,expected) in [("/sjz/tasks",360,360),("/sjz/tasks",-1,0),("/sjz/tasks",1000001,0),("/sjz/tasks?secret=test",200,0),("/web/payment",500,0)] {
    scrollTabs.items[0].url = link("https://tfamily.sdfj.org"+path)
    scrollTabs.items[0].offset = y
    let encoded = try JSONEncoder().encode(scrollTabs)
    check((Tabs.restore(encoded).items[0].offset ?? 0) == expected)
}

// 官方账号载荷：与实际 BFF 同形的测试数据，绝不包含真实凭据。
let testToken = "eyJhbGciOiJIUzI1NiJ9.ace-official-test.signature"
let testUser: [String: Any] = ["userId": NSNumber(value: 24442464), "nickName": "测试昵称", "headPortrait": "https://img.example/a.png", "phone": "13600000000", "email": "user@example.test", "memberIdentityConfirmed": true, "nested": ["points": 12, "tags": ["a", "b"]]]
check(OfficialAccountCodec.validToken(testToken))
check(OfficialAccountCodec.validRequestId("7E4C283A-47D7-4EEA-A6D4-2293CA17F682"))
for bad in ["", "short", "has space and is long enough", "中文中文中文中文中文中文中文中文"] { check(!OfficialAccountCodec.validToken(bad)) }
for bad in ["", "has space", "../../x", String(repeating:"a",count:101)] { check(!OfficialAccountCodec.validRequestId(bad)) }
let account = try OfficialAccountCodec.create(token: testToken, user: testUser)
let accountObject = try JSONSerialization.jsonObject(with: Data(account.utf8)) as! [String: Any]
let officialExtra = accountObject["extra"] as! [String: Any]
let officialRaw = officialExtra["raw"] as! [String: Any]
let officialCurrent = officialRaw["currentUser"] as! [String: Any]
check(accountObject["userId"] as? String == "24442464")
check(accountObject["token"] as? String == testToken)
check(accountObject["nickname"] as? String == "测试昵称")
check(accountObject["avatarUrl"] as? String == "https://img.example/a.png")
check(accountObject["phone"] as? String == "13600000000")
check(officialExtra["token"] as? String == testToken && officialExtra["userId"] as? String == "24442464")
check(officialExtra["refreshToken"] as? String == "" && (officialExtra["expiresIn"] as? NSNumber)?.intValue == 0)
check(officialExtra["phone"] as? String == "13600000000" && officialExtra["email"] as? String == "user@example.test")
check((officialCurrent["memberIdentityConfirmed"] as? NSNumber)?.boolValue == true)
check((officialCurrent["nested"] as? [String: Any])?["points"] as? NSNumber != nil)
check(!account.contains("\\/"))
for user in [["userId": "0"], ["nickName": "no id"]] {
    do { _ = try OfficialAccountCodec.create(token: testToken, user: user); check(false) }
    catch let error as OfficialAccountError { check(error == .invalidProfile) } catch { check(false) }
}
for bad in ["", " tiny ", String(repeating:"x",count:20000)] {
    do { _ = try OfficialAccountCodec.create(token: bad, user: testUser); check(false) }
    catch let error as OfficialAccountError { check(error == .invalidToken) } catch { check(false) }
}
let envelope = try JSONSerialization.data(withJSONObject: ["code": 200, "msg": "ok", "data": testUser])
let homeAccount = try OfficialAccountCodec.fromHomeResponse(envelope, token: testToken)
let homeObject = try JSONSerialization.jsonObject(with: Data(homeAccount.utf8)) as! [String: Any]
check(NSDictionary(dictionary: homeObject).isEqual(to: accountObject))
for bad in [try JSONSerialization.data(withJSONObject: ["code": 401, "data": testUser]), Data("not-json".utf8), Data(repeating: 32, count: 262145)] {
    do { _ = try OfficialAccountCodec.fromHomeResponse(bad, token: testToken); check(false) }
    catch let error as OfficialAccountError { check(error == .invalidResponse) } catch { check(false) }
}
do { _ = try OfficialAccountCodec.fromHomeResponse(try JSONSerialization.data(withJSONObject: ["code": 200, "data": ["userId": "0"]]), token: testToken); check(false) }
catch let error as OfficialAccountError { check(error == .invalidProfile) } catch { check(false) }

// 偏好变换：保留任意无关类型，只写账号；缺失时只新增目标键。
let oldAccount = "{\"userId\":\"26043983\",\"token\":\"old-sample\"}"
let originalPrefs: [String: Any] = ["flutter.tf_account_user_json": oldAccount, "bool": true, "number": 17, "string": "原值", "date": Date(timeIntervalSince1970: 1234.5), "bytes": Data([0, 1, 2, 255]), "nested": ["a": [1, 2, 3]], "UMENGIDFV": "fixture"]
let originalPlist = try PropertyListSerialization.data(fromPropertyList: originalPrefs, format: .binary, options: 0)
check((originalPlist[0] as UInt8) == 0x62) // bplist00
let replacedPlist = try OfficialPreferences.replacingAccount(in: originalPlist, with: account)
try OfficialPreferences.verify(original: originalPlist, modified: replacedPlist, account: account)
let replacedObject = try PropertyListSerialization.propertyList(from: replacedPlist, options: [], format: nil) as! [String: Any]
check(replacedObject.count == originalPrefs.count && replacedObject["nested"] as? [String: Any] != nil)
var noAccount = originalPrefs
noAccount.removeValue(forKey: "flutter.tf_account_user_json")
let withoutAccount = try PropertyListSerialization.data(fromPropertyList: noAccount, format: .xml, options: 0)
let inserted = try OfficialPreferences.replacingAccount(in: withoutAccount, with: account)
try OfficialPreferences.verify(original: withoutAccount, modified: inserted, account: account)
let insertedObject = try PropertyListSerialization.propertyList(from: inserted, options: [], format: nil) as! [String: Any]
check(insertedObject.count == noAccount.count + 1)
do { _ = try OfficialPreferences.replacingAccount(in: Data("broken".utf8), with: account); check(false) }
catch let error as OfficialPreferencesError { check(error == .invalidPropertyList) } catch { check(false) }
for bad in ["{}", "[]", account.replacingOccurrences(of: "\"extra\"", with: "\"other\"")] {
    do { _ = try OfficialPreferences.replacingAccount(in: originalPlist, with: bad); check(false) }
    catch let error as OfficialPreferencesError { check(error == .invalidAccount) } catch { check(false) }
}
var tampered = replacedObject
tampered["number"] = 18
let tamperedPlist = try PropertyListSerialization.data(fromPropertyList: tampered, format: .binary, options: 0)
do { try OfficialPreferences.verify(original: originalPlist, modified: tamperedPlist, account: account); check(false) }
catch let error as OfficialPreferencesError { check(error == .verificationFailed) } catch { check(false) }

// 文件写入：真实落盘、回读、并发变化不改目标、拒绝非普通文件。
let writerDir = FileManager.default.temporaryDirectory.appendingPathComponent("ace-official-writer-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: writerDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: writerDir) }
let prefsFile = writerDir.appendingPathComponent("com.sf.tf.plist")
try originalPlist.write(to: prefsFile, options: .withoutOverwriting)
try OfficialSessionWriter.write(replacement: replacedPlist, over: originalPlist, at: prefsFile)
check(try Data(contentsOf: prefsFile) == replacedPlist)
check((try FileManager.default.attributesOfItem(atPath: writerDir.path))[.type] as? FileAttributeType == .typeDirectory)
let concurrent = Data("changed-by-app".utf8)
try concurrent.write(to: prefsFile, options: .atomic)
do { try OfficialSessionWriter.write(replacement: originalPlist, over: replacedPlist, at: prefsFile); check(false) }
catch let error as OfficialSessionWriteError { check(error == .concurrentUpdate) } catch { check(false) }
check(try Data(contentsOf: prefsFile) == concurrent)
do { try OfficialSessionWriter.write(replacement: Data(repeating: 1, count: 8_000_001), over: concurrent, at: prefsFile); check(false) }
catch let error as OfficialSessionWriteError { check(error == .tooLarge) } catch { check(false) }
do { try OfficialSessionWriter.write(replacement: originalPlist, over: originalPlist, at: writerDir); check(false) }
catch let error as OfficialSessionWriteError { check(error == .invalidTarget) } catch { check(false) }
check(try FileManager.default.contentsOfDirectory(atPath: writerDir.path) == ["com.sf.tf.plist"])
print("Policy checks passed:", checks)
