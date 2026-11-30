#!/usr/bin/env bash
# android44iso.sh: Android-x86 4.4 em QEMU (KVM se existir, senão TCG). NÃO TESTADO.
# Uso:
#   ./android44iso.sh deps               instala QEMU e adb
#   ./android44iso.sh install ISO|URL    boota a ISO para instalar no disco virtual (VNC 127.0.0.1:5900)
#   ./android44iso.sh run                boota o disco instalado em segundo plano e encaminha a porta do adb
#   ./android44iso.sh adb                adb connect localhost:5555
#   ./android44iso.sh stop               encerra a VM
# Variáveis: DISK=$HOME/android44.qcow2 DISK_SIZE=8G MEM=1024 VNC=0 ADB_PORT=5555
# Na instalação (via cliente VNC) escolha "Installation - Install Android-x86 to harddisk".
# Se o adb não conectar, ative a depuração USB nas opções de desenvolvedor do guest (?).
set -euo pipefail

DISK="${DISK:-$HOME/android44.qcow2}"; DISK_SIZE="${DISK_SIZE:-8G}"
MEM="${MEM:-1024}"; VNC="${VNC:-0}"; PORT="${ADB_PORT:-5555}"
PIDFILE="${PIDFILE:-/tmp/android44iso.pid}"

need() { command -v "$1" >/dev/null 2>&1; }

deps() {
  { apt-get update -qq && apt-get install -y -qq --no-install-recommends qemu-system-x86 qemu-utils android-tools-adb curl; } \
    || { echo "Falha no apt (precisa de root)"; exit 1; }
}

qemu_bin() {
  command -v qemu-system-i386 || command -v qemu-system-x86_64 \
    || { echo "QEMU ausente. Rode: $0 deps" >&2; exit 1; }
}

accel() {
  if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then echo kvm
  elif [ "$(nproc)" -gt 1 ]; then echo "tcg,thread=multi"
  else echo tcg; fi
}

# Monta e executa o QEMU. Argumentos extras vão para o QEMU.
run_qemu() {
  local bin acc; bin="$(qemu_bin)"; acc="$(accel)"
  echo "QEMU: $bin | accel: $acc | RAM: ${MEM}M | VNC: 127.0.0.1:$((5900 + VNC)) | adb: localhost:$PORT" >&2
  "$bin" -accel "$acc" -cpu max -m "$MEM" -smp "$(nproc)" \
    -drive "file=$DISK,format=qcow2,if=ide" \
    -vga std -device e1000,netdev=n0 \
    -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:${PORT}-:5555" \
    -display none -vnc "127.0.0.1:${VNC}" "$@"
}

ensure_disk() {
  need qemu-img || { echo "qemu-img ausente. Rode: $0 deps"; exit 1; }
  [ -e "$DISK" ] || qemu-img create -f qcow2 "$DISK" "$DISK_SIZE"
}

do_install() {
  local src="${1:-}" iso
  [ -n "$src" ] || { echo "Informe a ISO ou a URL: $0 install ARQUIVO.iso"; exit 1; }
  case "$src" in
    http://*|https://*) iso="$HOME/android44.iso"; curl -fL -o "$iso" "$src" ;;
    *) iso="$src" ;;
  esac
  [ -f "$iso" ] || { echo "ISO não encontrada: $iso"; exit 1; }
  ensure_disk
  run_qemu -cdrom "$iso" -boot d
}

do_run() {
  [ -e "$DISK" ] || { echo "Disco não existe. Rode primeiro: $0 install ISO"; exit 1; }
  run_qemu -daemonize -pidfile "$PIDFILE"
  echo "VM iniciada. Aguarde o boot e rode: $0 adb"
}

do_adb() { adb connect "localhost:$PORT"; adb devices; }

do_stop() {
  adb disconnect "localhost:$PORT" >/dev/null 2>&1 || true
  if [ -f "$PIDFILE" ]; then kill "$(cat "$PIDFILE")" 2>/dev/null || true; rm -f "$PIDFILE"; fi
  echo "Parado"
}

case "${1:-}" in
  deps)    deps ;;
  install) shift; do_install "${1:-}" ;;
  run)     do_run ;;
  adb)     do_adb ;;
  stop)    do_stop ;;
  *) echo "Uso: $0 [deps|install ISO|URL|run|adb|stop]"; exit 1 ;;
esac
