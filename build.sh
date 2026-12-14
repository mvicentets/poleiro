#!/bin/bash
# Compila o Poleiro e monta build/Poleiro.app (só precisa das Command Line Tools).
# Gera um app universal: roda em Macs com chip Apple e com Intel.
# Uso: ./build.sh            → build/Poleiro.app
#      ./build.sh --zip      → também dist/Poleiro.zip, pronto para publicar
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Poleiro.app
TMP=build/tmp
rm -rf "$APP" "$TMP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$TMP"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos14.0" \
    -o "$TMP/Poleiro-$arch" Sources/Poleiro/*.swift
done
lipo -create "$TMP/Poleiro-arm64" "$TMP/Poleiro-x86_64" -output "$APP/Contents/MacOS/Poleiro"
rm -rf "$TMP"

cp Info.plist "$APP/Contents/Info.plist"
if [ -f AppIcon.icns ]; then cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
# Assinatura sem certificado pago, mas com identidade fixa pelo nome do app: assim o macOS
# lembra as permissões (Automação, Calendário, pastas…) e o início automático entre versões.
codesign --force --sign - \
  --requirements '=designated => identifier "app.poleiro.island"' "$APP" >/dev/null
echo "Pronto: $APP"

if [ "${1:-}" = "--zip" ]; then
  mkdir -p dist
  rm -f dist/Poleiro.zip
  ditto -c -k --keepParent "$APP" dist/Poleiro.zip
  echo "Pronto: dist/Poleiro.zip"
fi
