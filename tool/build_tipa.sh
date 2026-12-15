#!/bin/bash
# 一键打未签名 iOS 包 — 同一包体产出 .tipa 与 .ipa 两种后缀
#
# 版本规则 (2026-10-07 用户定): 从 1.0.0 起用三段语义化版本 (主.次.修订),
# 不带 "+构建号" 后缀; 每次打包迭代前先在 pubspec.yaml 递增版本号。
# 同名重建包归档时自动加 -HHMM 时间戳, 历史版本永不清除 (旧包仍在 dist/ 可回滚)。
#
# 用法: tool/build_tipa.sh
# 效果 (由 pubspec.yaml 的 version 驱动):
#   - 显示名:     ZCode               恒定, 不携带版本号
#   - Bundle ID:  ai.zcode.zcodeapp   恒定 (覆盖安装, 数据容器共享);
#                 Widget 扩展联动为 ai.zcode.zcodeapp.widgets
#   - 产物:       dist/zcode-<ver>.tipa   TrollStore 约定后缀
#                 dist/zcode-<ver>.ipa    标准后缀 (越狱安装 / 自行重签)
#                 两者逐字节相同 (cp); 同名已存在时追加 -HHMM
# 构建: flutter build ios --release --no-codesign (镜像 env 内置)
set -euo pipefail
cd "$(dirname "$0")/.."

FLUTTER=${FLUTTER:-/Users/zhaolulu/development/flutter/bin/flutter}
export PUB_HOSTED_URL=${PUB_HOSTED_URL:-https://pub.flutter-io.cn}
export FLUTTER_STORAGE_BASE_URL=${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}

# ── 1. 读版本 (三段语义化, 无 +build) ─────────────────────
VER=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//; s/[[:space:]]*$//')
echo "$VER" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || {
  echo "❌ 版本号须为三段语义化格式 (如 1.0.0), 当前: $VER"
  echo "   规则: 每次打包迭代先在 pubspec.yaml 递增 (1.0.0 → 1.0.1 → 1.1.0 …)"
  exit 1
}
BUNDLE_ID="ai.zcode.zcodeapp"   # 恒定 (用户定): 覆盖安装, 数据容器共享
DISPLAY="ZCode"                 # 桌面名恒定, 不携带版本号
echo "▸ 版本 ${VER} → 名称「${DISPLAY}」 id ${BUNDLE_ID} (覆盖安装)"

# ── 2. 注入工程 (幂等: 兼容裸 id 和已带版本后缀的 id) ─────────
PBXP=ios/Runner.xcodeproj/project.pbxproj
# 可复现同一版构建号；只在工程已对齐当前发行版本时沿用数值。
STAMP=$(awk '/MARKETING_VERSION = / {gsub(/;/, "", $3); print $3; exit}' "$PBXP")
BUILD=$(awk '/CURRENT_PROJECT_VERSION = / {gsub(/;/, "", $3); print $3; exit}' "$PBXP")
if [[ "$STAMP" != "$VER" || ! "$BUILD" =~ ^[0-9]+$ ]]; then BUILD="$VER"; fi
# Runner 三处: 匹配 ai.zcode.zcodeapp; 或 ai.zcode.zcodeapp.v…; (不碰 RunnerTests/.widgets)
sed -E -i '' \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = ai\.zcode\.zcodeapp(\.v[0-9_]+)?;/PRODUCT_BUNDLE_IDENTIFIER = ${BUNDLE_ID};/g" \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = ai\.zcode\.zcodeapp(\.v[0-9_]+)?\.widgets;/PRODUCT_BUNDLE_IDENTIFIER = ${BUNDLE_ID}.widgets;/g" \
  -e "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = ${VER};/g" \
  -e "s/CURRENT_PROJECT_VERSION = [0-9.]+;/CURRENT_PROJECT_VERSION = ${BUILD};/g" \
  "$PBXP"
# 显示名 (plist 一律 python, 本机 plutil -extract json 会写回源文件!)
python3 - "$DISPLAY" <<'PY'
import plistlib, sys
p = 'ios/Runner/Info.plist'
d = plistlib.load(open(p, 'rb'))
d['CFBundleDisplayName'] = sys.argv[1]
plistlib.dump(d, open(p, 'wb'))
PY
echo "▸ 工程注入完成"

# ── 3. 构建 (完整日志落 build/ios-build.log, 失败时回显尾部) ─
mkdir -p build
if ! "$FLUTTER" build ios --release --no-codesign --build-name="$VER" --build-number="$BUILD" > build/ios-build.log 2>&1; then
  tail -40 build/ios-build.log
  echo "❌ 构建失败, 完整日志: build/ios-build.log"
  exit 1
fi
tail -2 build/ios-build.log

# ── 4. 校验产物关键值 ─────────────────────────────────────
python3 - "$BUNDLE_ID" "$DISPLAY" <<'PY'
import plistlib, sys
want, disp = sys.argv[1], sys.argv[2]
app = plistlib.load(open('build/ios/iphoneos/Runner.app/Info.plist', 'rb'))
assert app['CFBundleIdentifier'] == want, f"App id 错误: {app['CFBundleIdentifier']}"
assert app['CFBundleDisplayName'] == disp, f"显示名错误: {app['CFBundleDisplayName']}"
ext = plistlib.load(open('build/ios/iphoneos/Runner.app/PlugIns/ZcodeWidgets.appex/Info.plist', 'rb'))
assert ext['CFBundleIdentifier'] == want + '.widgets', f"扩展 id 错误: {ext['CFBundleIdentifier']}"
print(f"▸ 校验通过: {want} (+widgets), {disp}")
PY

# ── 5. 归档: 同一包体两种后缀 (同名重建加时间戳, 历史版本永不清除) ──
mkdir -p dist
BASE="zcode-${VER}"
if [ -e "dist/${BASE}.tipa" ] || [ -e "dist/${BASE}.ipa" ]; then
  BASE="zcode-${VER}-$(date +%H%M)"
fi
STAGE=$(mktemp -d)/Payload
ditto build/ios/iphoneos/Runner.app "$STAGE/Runner.app"
(cd "$(dirname "$STAGE")" && ditto -c -k --sequesterRsrc --keepParent Payload "$OLDPWD/dist/${BASE}.tipa")
cp "dist/${BASE}.tipa" "dist/${BASE}.ipa"
echo "✅ dist/${BASE}.tipa + dist/${BASE}.ipa ($(du -h "dist/${BASE}.tipa" | cut -f1))"
echo "   显示名 ${DISPLAY} | id ${BUNDLE_ID} (覆盖安装, 旧包仍在 dist/ 可回滚)"
