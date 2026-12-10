#!/bin/zsh
# Build and run the core tests (no device needed). Usage: Tests/run.sh
set -e
cd "${0:A:h}/.."
OUT=$(mktemp -d)
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swiftc -swift-version 5 -o "$OUT/coretests" DeviceCheckIn/Core/*.swift Tests/main.swift
SOCK="$OUT/fake-usbmuxd.sock"
python3 Tests/fake_usbmuxd.py "$SOCK" > "$OUT/fake.log" 2>&1 &
FAKE=$!
for i in {1..50}; do [[ -S "$SOCK" ]] && break; perl -e 'select(undef,undef,undef,0.1)'; done
# Throwaway ABM-style keys in both PEM formats; openssl then verifies the app's JWT signature
openssl ecparam -name prime256v1 -genkey -noout -out "$OUT/sec1.pem" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$OUT/sec1.pem" -out "$OUT/pkcs8.pem" 2>/dev/null
openssl ec -in "$OUT/sec1.pem" -pubout -out "$OUT/pub.pem" 2>/dev/null
ABM_TEST_PKCS8="$OUT/pkcs8.pem" ABM_TEST_SEC1="$OUT/sec1.pem" JWT_OUT="$OUT/jwt" "$OUT/coretests" "$OUT" "$SOCK"; RC=$?
for f in "$OUT"/jwt-*; do
  [[ -f "$f" ]] || continue
  python3 - "$f" "$OUT" <<'PY' || RC=1
import base64, subprocess, sys
jwt = open(sys.argv[1]).read().strip(); out = sys.argv[2]
h, p, s = jwt.split(".")
b = lambda x: base64.urlsafe_b64decode(x + "=" * (-len(x) % 4))
sig = b(s); r, s_ = int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big")
def der_int(n):
    v = n.to_bytes((n.bit_length() + 8) // 8 or 1, "big")
    return b"\x02" + bytes([len(v)]) + v
seq = der_int(r) + der_int(s_)
open(out + "/sig.der", "wb").write(b"\x30" + bytes([len(seq)]) + seq)
open(out + "/input", "wb").write((h + "." + p).encode())
res = subprocess.run(["openssl", "dgst", "-sha256", "-verify", out + "/pub.pem", "-signature", out + "/sig.der", out + "/input"], capture_output=True, text=True)
name = sys.argv[1].rsplit("-", 1)[1]
print(f"openssl verifies {name} JWT signature: {res.stdout.strip() or res.stderr.strip()}")
sys.exit(0 if "Verified OK" in res.stdout else 1)
PY
done
kill $FAKE 2>/dev/null
if [[ -n "$KEEP" ]]; then echo "kept: $OUT"; else rm -rf "$OUT"; fi
exit $RC
