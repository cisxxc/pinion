#!/bin/bash
# Signs a small iPhone app with Pinion and has Apple's own codesign check the result.
# Everything it uses is made on the spot and thrown away. Needs a Mac with Xcode.
#
# Set KEEP to a folder to keep the files it signed with, for check-app.sh.
#
# The certificate is made up, so codesign can't confirm that it came from Apple. It can and does
# check everything else: every hash, every sealed file, and that nested code is signed properly.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
openssl=/usr/bin/openssl
team=TESTTEAM01

swift build -c release --product pinion
pinion=$(swift build -c release --show-bin-path)/pinion

# An authority, a certificate from it, and a profile
cat > "$work/ids.cnf" <<CNF
[req]
distinguished_name = name
prompt = no
[name]
CN = Pinion Signature Check
OU = $team
[authority]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign
[leaf]
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
$openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config "$work/ids.cnf" -extensions authority -subj "/CN=Pinion Check Authority" -keyout "$work/ca.key" -out "$work/ca.pem" 2>/dev/null
$openssl req -newkey rsa:2048 -nodes -config "$work/ids.cnf" -keyout "$work/key.pem" -out "$work/leaf.csr" 2>/dev/null
$openssl x509 -req -in "$work/leaf.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -set_serial 7 -days 30 -extfile "$work/ids.cnf" -extensions leaf -out "$work/cert.pem" 2>/dev/null
export_p12() { "$1" pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -certfile "$work/ca.pem" -out "$2" -passout pass:test; }
export_p12 $openssl "$work/id.p12"
der=$($openssl x509 -in "$work/cert.pem" -outform DER | base64)
cat > "$work/profile.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Name</key><string>Check</string>
<key>TeamIdentifier</key><array><string>$team</string></array>
<key>ExpirationDate</key><date>2099-01-01T00:00:00Z</date>
<key>ProvisionedDevices</key><array><string>1</string></array>
<key>DeveloperCertificates</key><array><data>$der</data></array>
<key>Entitlements</key><dict>
<key>application-identifier</key><string>$team.*</string>
<key>get-task-allow</key><true/>
</dict></dict></plist>
PLIST

# An app with a framework in it
app="$work/Payload/Check.app"
mkdir -p "$app/Frameworks/Kit.framework" "$app/en.lproj"
echo 'int kit(void) { return 1; }' > "$work/kit.c"
echo 'int kit(void); int main(void) { return kit(); }' > "$work/main.c"
cc="xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=27.0"
$cc -dynamiclib -install_name @rpath/Kit.framework/Kit "$work/kit.c" -o "$app/Frameworks/Kit.framework/Kit"
$cc "$work/main.c" "$app/Frameworks/Kit.framework/Kit" -Wl,-rpath,@executable_path/Frameworks -o "$app/Check"
info() { plutil -create xml1 "$1"; plutil -insert CFBundleIdentifier -string "$2" "$1"; plutil -insert CFBundleExecutable -string "$3" "$1"; plutil -insert CFBundlePackageType -string "$4" "$1"; plutil -insert CFBundleShortVersionString -string 1.0 "$1"; }
info "$app/Info.plist" test.check Check APPL
info "$app/Frameworks/Kit.framework/Info.plist" test.kit Kit FMWK
echo '"a" = "b";' > "$app/en.lproj/Localizable.strings"
echo hello > "$app/data.txt"
(cd "$work" && zip -qry in.ipa Payload)

PINION_PASSWORD=test "$pinion" sign --ipa "$work/in.ipa" --p12 "$work/id.p12" --profile "$work/profile.plist" --out "$work/out.ipa"
unzip -q "$work/out.ipa" -d "$work/out"
signed="$work/out/Payload/Check.app"

check() {
    # Fails at the end over who issued the certificate, so go by what it says about the rest.
    local said
    said=$(codesign --verify --strict --deep --verbose=4 "$1" 2>&1 || true)
    echo "$said"
    if grep -qE 'invalid|modified|missing|not signed|malformed|unsealed|added' <<< "$said"; then return 1; fi
    grep -qE 'valid on disk|CSSMERR_TP_NOT_TRUSTED' <<< "$said"
}
# OpenSSL 3 protects .p12 files in a newer way, which Apple only learnt to open recently.
modern=$(brew --prefix openssl@3 2>/dev/null)/bin/openssl
if [ -x "$modern" ]; then
    echo "== opens a .p12 from $("$modern" version)"
    export_p12 "$modern" "$work/modern.p12"
    PINION_PASSWORD=test "$pinion" sign --ipa "$work/in.ipa" --p12 "$work/modern.p12" --profile "$work/profile.plist" --out "$work/modern.ipa"
fi

echo "== codesign"
check "$signed/Frameworks/Kit.framework"
check "$signed"
codesign -dvvv "$signed" 2>&1 | grep -E 'Identifier|TeamIdentifier|CodeDirectory|Sealed|CDHash='
codesign -d --entitlements - --xml "$signed" 2>/dev/null | plutil -extract application-identifier raw - | grep -qx "$team.test.check"

echo "== the check notices tampering"
cp -R "$signed" "$work/changed.app"
echo changed > "$work/changed.app/data.txt"
if check "$work/changed.app" > /dev/null; then echo "a changed file went unnoticed"; exit 1; fi

echo "== permissions are encoded the way Apple encodes them"
codesign -d --entitlements "$work/entitlements.plist" --xml "$signed" 2>/dev/null
cp "$app/Check" "$work/reference"
codesign -s - -f --generate-entitlement-der --entitlements "$work/entitlements.plist" "$work/reference" 2>/dev/null
codesign -d --entitlements "$work/ours.der" --der "$signed" 2>/dev/null
codesign -d --entitlements "$work/apples.der" --der "$work/reference" 2>/dev/null
cmp "$work/ours.der" "$work/apples.der"
if [ -n "${KEEP:-}" ]; then
    mkdir -p "$KEEP"
    cp "$work/in.ipa" "$work/id.p12" "$work/profile.plist" "$KEEP"
fi
echo "All good"
