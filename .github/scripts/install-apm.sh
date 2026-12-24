#!/usr/bin/env bash
# Puts the pinned APM release into ~/apm for the tests, after checking its checksum.
set -euo pipefail
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) n=apm-linux-x86_64.tar.gz sum=f5b5004087630ac5be6b038c53cf701861c51312c0c39f478840f439c683a9a7 ;;
  Darwin-arm64) n=apm-darwin-arm64.tar.gz sum=bd0e49c80de5753f036526f0a49a414ee93d8b9edb58f116c8c15494ec80e61d ;;
  MINGW*-x86_64 | MSYS*-x86_64) n=apm-windows-x86_64.zip sum=9b9fee4b559f7814ef9050c7b14c766e27e3b9a581f1678c28b1730ac764ca4a ;;
  *) echo "no pinned APM release for $(uname -sm)" >&2; exit 1 ;;
esac
mkdir -p "$HOME/apm"
cd "$HOME/apm"
curl -fsSL -o "$n" "https://github.com/microsoft/apm/releases/download/v0.40.1/$n"
python3 - "$n" "$sum" <<'PY'
import hashlib, sys
got = hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()
sys.exit(0 if got == sys.argv[2] else f"checksum mismatch: {got}")
PY
case $n in *.zip) python3 -m zipfile -e "$n" . ;; *) tar xzf "$n" ;; esac
mv "${n%%.*}" bin
echo "installed APM in $HOME/apm/bin"
