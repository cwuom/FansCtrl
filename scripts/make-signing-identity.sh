#!/bin/bash
# 在登录钥匙串里创建自签名的代码签名证书“MacSteward Local Signing”，之后 build-app.sh 会自动用它签名。
#
# 为什么需要：ad-hoc 签名的 App 每次构建代码哈希都不同，系统把辅助功能、完全磁盘访问、自动化等授权
# 当成另一个 App，升级后要重新授权。用固定证书签名后，系统按“标识符 + 证书”识别，升级不丢授权。
# 发布的版本要一直用同一张证书签名，所以证书要妥善备份（钥匙串访问里导出 .p12）。
#
# 自签名证书不能让 Gatekeeper 放行（那需要付费的 Developer ID），首次打开的提示和 ad-hoc 相同。
set -euo pipefail

NAME="MacSteward Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "钥匙串里已经有“$NAME”，无需重复创建"
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/macsteward-sign.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PASS="$(uuidgen)"

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
# macOS 的 security 只认旧式加密的 p12；OpenSSL 3 需要 -legacy，LibreSSL 没有这个参数
LEGACY=""
openssl pkcs12 -help 2>&1 | grep -q -- "-legacy" && LEGACY="-legacy"
openssl pkcs12 -export $LEGACY -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -out "$WORK/identity.p12" -passout "pass:$PASS"
# -T 允许 codesign 使用私钥，签名时不再弹窗询问
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "已在登录钥匙串创建“$NAME”。重新运行 scripts/build-app.sh 即会用它签名。"
