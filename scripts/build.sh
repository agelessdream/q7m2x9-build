#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcodebuild -version | tee build/xcode-version.txt
git rev-parse HEAD > build/revision.txt
plutil -lint App/Info.plist ACE.xcodeproj/project.pbxproj
swiftc App/Policy.swift App/OfficialAccount.swift App/OfficialPreferences.swift App/OfficialSessionWriter.swift Tests/main.swift -o build/policy
build/policy | tee build/swift-tests.txt
node --test Tests/bridge.mjs | tee build/bridge-tests.txt
# 固定官方 CocoaPods AlipaySDK-iOS 15.8.30 的发行包，核验 SHA 后才解压。
curl --fail --silent --show-error --retry 3 --max-time 100 --proto '=https' -o build/alipay.zip 'https://mdn.alipayobjects.com/mobilecashier_res/afts/file/lEoLQ64WOGAAAAAAAAAAAAAADnW6AQBr'
echo '9391ce3555c86321d19a67eaf6b8a04702582476a90e19e3b75e141a33d98e70  build/alipay.zip' | shasum -a 256 -c -
unzip -qo build/alipay.zip 'AlipaySDK.xcframework/ios-arm64/*' 'AlipaySDK.bundle/*' LICENSE -d build/alipay
# 复用现有品牌资源，生成应用商店图标槽。
swift scripts/icon.swift
xcodebuild -project ACE.xcodeproj -scheme ACE -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/Release CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee build/xcodebuild.log
app=build/Release/Build/Products/Release-iphoneos/ACE.app
if grep -Eq '\.swift:[0-9]+:[0-9]+: warning:' build/xcodebuild.log; then echo "Swift warnings must be reviewed"; exit 1; fi
test -s "$app/Bridge.js"
ditto build/alipay/AlipaySDK.bundle "$app/AlipaySDK.bundle"
cp build/alipay/LICENSE "$app/AlipaySDK-LICENSE.txt"
test -s "$app/AlipaySDK.bundle/refresh@2x.png"
nm "$app/ACE" > build/ace-symbols
grep -Fq '_OBJC_CLASS_$_AlipaySDK' build/ace-symbols || strings "$app/ACE" | grep -F 'payOrder:fromScheme:callback:' > build/alipay-selector.txt
echo 'AlipaySDK-iOS 15.8.30 linked; resources verified' | tee build/alipay.txt
test ! -e "$app/embedded.mobileprovision"
test ! -d "$app/_CodeSignature"
if codesign -d "$app" 2>/dev/null; then echo "Unexpected signature"; exit 1; fi
lipo "$app/ACE" -verify_arch arm64
xcrun vtool -show-build "$app/ACE" | tee build/sdk.txt
grep -Eq 'minos +17\.0([.]0)?[[:space:]]*$' build/sdk.txt
python3 - "$app" <<'PY'
import sys,plistlib,pathlib
app=pathlib.Path(sys.argv[1])
p=plistlib.loads((app/'Info.plist').read_bytes())
assert p['CFBundleIdentifier']=='org.sdfj.acehighmember.ios' and p['MinimumOSVersion'] in ('17.0','17.0.0')
assert p['CFBundleDisplayName']=='ACE高会助手' and p['CFBundleExecutable']=='ACE'
assert p['CFBundleURLTypes'][0]['CFBundleURLSchemes']==['acehighmemberiospay']
assert (app/'Bridge.js').read_bytes()==pathlib.Path('App/Bridge.js').read_bytes()
assert (app/'Assets.car').stat().st_size > 0
print(p['CFBundleShortVersionString'],p['CFBundleVersion'])
assert not any(f.suffix in ('.mobileprovision','.p12','.pem','.key','.swift','.java') or f.is_symlink() for f in app.rglob('*'))
PY
mkdir -p build/Payload
ditto "$app" build/Payload/ACE.app
(cd build && ditto -c -k --keepParent Payload ACE-unsigned.ipa && unzip -tq ACE-unsigned.ipa && shasum -a 256 ACE-unsigned.ipa > SHA256.txt)
