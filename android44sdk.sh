#!/usr/bin/env bash
# android44sdk.sh: Android 4.4 (API 19) via SDK/AVD do Google, sem KVM. NÃO TESTADO.
# Uso: ./android44sdk.sh [all|install|start|wait|stop|status]   (padrão: all)
# Variáveis: API=19 TAG=default ABI=x86 SDK=$HOME/android-sdk AVD=kitkat MEM=1024 WAIT=1800
# Se o x86 recusar iniciar sem aceleração, tente: ABI=armeabi-v7a ./android44sdk.sh all
set -euo pipefail

API="${API:-19}"; TAG="${TAG:-default}"; ABI="${ABI:-x86}"
SDK="${SDK:-$HOME/android-sdk}"; AVD="${AVD:-kitkat}"; MEM="${MEM:-1024}"
PKG="system-images;android-${API};${TAG};${ABI}"
LOG="${LOG:-/tmp/android44sdk-emulator.log}"
BASE="https://dl.google.com/android/repository"
export ANDROID_HOME="$SDK" ANDROID_SDK_ROOT="$SDK"
export PATH="$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:$SDK/emulator:$PATH"

need() { command -v "$1" >/dev/null 2>&1; }

deps() {
  local miss=()
  for c in curl unzip python3; do need "$c" || miss+=("$c"); done
  need java || miss+=("openjdk-17-jre-headless")
  if [ "${#miss[@]}" -gt 0 ]; then
    echo "Instalando: ${miss[*]}"
    { apt-get update -qq && apt-get install -y -qq --no-install-recommends "${miss[@]}"; } \
      || { echo "Falha no apt (precisa de root). Instale: ${miss[*]}"; exit 1; }
  fi
}

# Descobre a URL atual do cmdline-tools lendo o catálogo oficial
cmdline_url() {
  python3 - <<'PY'
import urllib.request, xml.etree.ElementTree as ET
t = lambda e: e.tag.split('}')[-1]
r = ET.fromstring(urllib.request.urlopen("https://dl.google.com/android/repository/repository2-3.xml", timeout=30).read())
for rp in r.iter():
    if t(rp) == "remotePackage" and rp.get("path") == "cmdline-tools;latest":
        for a in rp.iter():
            if t(a) == "archive" and next((e.text for e in a.iter() if t(e) == "host-os"), "") == "linux":
                print(next(e.text for e in a.iter() if t(e) == "url"))
                raise SystemExit
PY
}

install_sdk() {
  deps
  mkdir -p "$SDK/cmdline-tools"
  if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
    local rel; rel="$(cmdline_url)"
    [ -n "$rel" ] || { echo "URL do cmdline-tools não encontrada"; exit 1; }
    echo "Baixando $rel"
    curl -fL -o /tmp/cmdline-tools.zip "$BASE/$rel"
    rm -rf /tmp/cmdline-extract && unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-extract
    rm -rf "$SDK/cmdline-tools/latest" && mv /tmp/cmdline-extract/cmdline-tools "$SDK/cmdline-tools/latest"
  fi
  yes | sdkmanager --licenses >/dev/null 2>&1 || true
  sdkmanager "platform-tools" "emulator" "$PKG"
  echo no | avdmanager create avd -n "$AVD" -k "$PKG" --force
  echo "Instalado: $PKG | AVD: $AVD"
}

start_emu() {
  need emulator || { echo "Emulador ausente. Rode: $0 install"; exit 1; }
  adb start-server >/dev/null 2>&1 || true
  if adb devices | grep -q "^emulator-"; then echo "Emulador já está rodando"; return 0; fi
  nohup emulator -avd "$AVD" -no-window -no-audio -no-boot-anim -no-snapshot \
    -no-accel -gpu swiftshader_indirect -memory "$MEM" >"$LOG" 2>&1 &
  local pid=$!
  echo "Emulador iniciado (pid $pid, log: $LOG)"
  sleep 10
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "O emulador encerrou. Últimas linhas do log:"; tail -n 15 "$LOG"
    grep -qi "acceleration" "$LOG" && echo "Dica: o x86 pode exigir aceleração. Tente: ABI=armeabi-v7a $0 install && ABI=armeabi-v7a $0 start"
    exit 1
  fi
}

wait_boot() {
  local limit="${WAIT:-1800}" t=0
  echo "Aguardando boot (sem KVM pode levar muitos minutos, limite ${limit}s)..."
  timeout "$limit" adb wait-for-device || { echo "Nenhum dispositivo apareceu"; return 1; }
  until [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; do
    sleep 10; t=$((t + 10)); echo "  ${t}s..."
    [ "$t" -ge "$limit" ] && { echo "Tempo esgotado"; return 1; }
  done
  adb devices
  echo "Pronto. Use: adb shell"
}

stop_emu() { adb emu kill 2>/dev/null || true; echo "Parado"; }

status() {
  echo "KVM: $([ -e /dev/kvm ] && echo sim || echo nao) | CPUs: $(nproc) | RAM MB: $(free -m | awk '/Mem/{print $2}')"
  adb devices -l 2>/dev/null || true
  [ -f "$LOG" ] && tail -n 5 "$LOG" || true
}

case "${1:-all}" in
  all)     install_sdk; start_emu; wait_boot ;;
  install) install_sdk ;;
  start)   start_emu ;;
  wait)    wait_boot ;;
  stop)    stop_emu ;;
  status)  status ;;
  *) echo "Uso: $0 [all|install|start|wait|stop|status]"; exit 1 ;;
esac
