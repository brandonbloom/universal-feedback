set -euxo pipefail
echo "$TOKEN" | gh auth login --with-token
S="$HOME/Library/Application Support/UFB/Dogfood"
# self-signed certificate
cat > /tmp/c.cnf <<C
[req]
distinguished_name=d
x509_extensions=x
prompt=no
[d]
CN=UFB Test Signing
[x]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/k.pem -out /tmp/c.pem -days 3 -config /tmp/c.cnf
/usr/bin/openssl pkcs12 -export -inkey /tmp/k.pem -in /tmp/c.pem -out /tmp/c.p12 -passout pass:x
security create-keychain -p x t.keychain; security unlock-keychain -p x t.keychain; security set-keychain-settings t.keychain
security import /tmp/c.p12 -k t.keychain -P x -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k x t.keychain >/dev/null
security list-keychains -d user -s t.keychain login.keychain
export UFB_SIGN_IDENTITY="UFB Test Signing"
Q=$HOME/queue; mkdir -m 700 "$Q"
export UFB_SKIP_SNAPSHOTS=1 GIT_LFS_SKIP_SMUDGE=1
gui=gui/$(id -u)
show() { for j in composer receiver updater; do launchctl print $gui/com.fulbloom.ufb.$j | grep -E '^\s*(state|pid|last exit code|runs) =' || true; done; ls -la "$S"; cat "$S/update.log" "$S/receiver.log" || true; }
trap show EXIT
exe() { pid=$(launchctl print $gui/com.fulbloom.ufb.$1 | awk '/^\tpid = /{print $3}'); [ -n "$pid" ] && lsof -a -p "$pid" -d txt -Fn | grep -m1 -o 'Dogfood/[0-9a-f]\{64\}\.[a-z]*'; }
waitfor() { for i in $(seq 1 100); do if eval "$1"; then return 0; fi; sleep 3; done; echo "TIMEOUT $1"; return 1; }
on_current() { [ "$(exe composer)" = "Dogfood/$(basename "$(readlink "$S/Current.app")")" ] && [ "$(exe receiver)" = "Dogfood/$(basename "$(readlink "$S/Current.ufb")")" ]; }
cp apps/macos/dogfood.py /tmp/ufb-install.py
# port taken check
python3 -m http.server 57704 --bind 127.0.0.1 >/dev/null 2>&1 & srv=$!
sleep 2
if python3 /tmp/ufb-install.py --verified-tree HEAD --install --port 57704 --directory "$Q"; then exit 9; fi
kill $srv; sleep 1
time python3 /tmp/ufb-install.py --verified-tree HEAD --install --port 57704 --directory "$Q"
waitfor on_current; curl -sf http://127.0.0.1:57704/.well-known/ufb.json
codesign -d -r- "$S/Current.app" "$S/Current.ufb" 2>&1 | tee /tmp/dr1
codesign -d --entitlements - "$S/Current.app/Contents/PlugIns/"*.appex 2>&1 | head -20
echo "=== failure path: main is behind this branch, so the gate refuses it"
waitfor '[ -f "$S/update-failure.json" ]'; cat "$S/update-failure.json"; on_current
echo "=== local newer build of both parts: receiver follows app after quiet period"
git config user.name t; git config user.email t@example.com
echo '// test' >> cmd/ufb/main.go; echo '// test' >> apps/macos/Sources/Feedback/Update.swift
git commit -qam test
before=$(exe composer) rb=$(exe receiver)
python3 /tmp/ufb-install.py --verified-tree HEAD; date
[ "$(exe composer)" = "$before" ]; [ "$(exe receiver)" = "$rb" ]
waitfor '[ "$(exe composer)" != "$before" ] && [ -n "$(exe composer)" ]'; date; [ "$(exe receiver)" = "$rb" ] && echo "receiver still old when app moved"
waitfor on_current; date
codesign -d -r- "$S/Current.app" "$S/Current.ufb" 2>&1 | tee /tmp/dr2
diff <(grep designated /tmp/dr1) <(grep designated /tmp/dr2) && echo "same signing requirement"
waitfor '[ "$(ls "$S" | grep -cE "^[0-9a-f]{64}")" = 2 ]'
echo "=== real update through gate"
git fetch origin main
p=$(git rev-parse origin/main^1); before=$(exe composer)
rm -f "$S/update-failure.json"; printf %s "$p" > "$S/verified-main"
waitfor '[ "$(cat "$S/verified-main")" = "$(git rev-parse origin/main)" ]' || waitfor '[ "$(cat "$S/verified-main")" = "$(git rev-parse origin/main)" ]'
waitfor on_current; [ "$(exe composer)" != "$before" ]
curl -sf http://127.0.0.1:57704/.well-known/ufb.json
echo ALL PASSED
