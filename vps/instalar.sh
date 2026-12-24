#!/bin/bash
# vps/instalar.sh — instala el Fuzz Lab en el VPS (Ubuntu 24.04, x86-64).
# Installs Fuzz Lab on the VPS. Se puede repetir: actualiza lo que cambió.
#   sudo ./vps/instalar.sh --ver        muestra qué haría, sin tocar nada
#   sudo ./vps/instalar.sh [--lector javier] [--disco-gb 30]
set -euo pipefail
AQUI=$(cd "$(dirname "$(readlink -f "$0")")" && pwd); REPO=$(dirname "$AQUI")
CFORGE_HERRAMIENTA=6.29.0       # C-Forge con que se compilan las herramientas del laboratorio
CFORGE_SHA=39d52cc903c55056544fd06f5974cb55e291acc2fed0912f5951f9fc408aa399
GH_VERSION=2.89.0
GH_SHA=d0422caade520530e76c1c558da47daebaa8e1203d6b7ff10ad7d6faba3490d8
LECTOR=""; DISCO=30; VER=0
while [ $# -gt 0 ]; do case "$1" in
    --ver) VER=1 ;; --lector) LECTOR=$2; shift ;; --disco-gb) DISCO=$2; shift ;;
    *) echo "opción desconocida: $1" >&2; exit 2 ;; esac; shift; done
[[ "$DISCO" =~ ^[0-9]+$ ]] && [ "$DISCO" -ge 2 ] || { echo "--disco-gb no válido" >&2; exit 2; }

paso() { echo; echo "▸ $1"; }
hacer() { if [ "$VER" -eq 1 ]; then echo "    $*"; else timeout 900 "$@"; fi; }
bajar() { # URL DESTINO SHA256
    if [ "$VER" -eq 1 ]; then echo "    bajar $1 y comprobar SHA-256 $3"; return; fi
    timeout 300 curl -fsSL --proto '=https' -o "$2" "$1"
    echo "$3  $2" | sha256sum --check --quiet --strict || { echo "🚨 la suma de $1 no coincide: no se instala" >&2; exit 1; }
}

if [ "$VER" -eq 0 ]; then
    [ "$(id -u)" -eq 0 ] || { echo "córrelo con sudo" >&2; exit 1; }
    systemctl is-active --quiet fuzzlab-sesion && { echo "hay una sesión en curso: «fuzzlab parar» primero" >&2; exit 1; }
fi
[ "$(uname -m)" = x86_64 ] || { echo "solo x86-64" >&2; exit 1; }
. /etc/os-release; [ "$ID-$VERSION_ID" = ubuntu-24.04 ] || { echo "probado solo en Ubuntu 24.04 (este es $ID $VERSION_ID)" >&2; exit 1; }
[ "$(stat -fc %T /sys/fs/cgroup)" = cgroup2fs ] || { echo "hace falta cgroup v2" >&2; exit 1; }
[ -z "$LECTOR" ] || id "$LECTOR" > /dev/null

paso "1. Paquetes de Ubuntu: bubblewrap y age (más curl, git, openssl y e2fsprogs si faltan)"
hacer apt-get update -q
# --no-upgrade: no actualiza nada que ya esté; NEEDRESTART_SUSPEND: no reinicia otros servicios.
hacer env DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get install -y -q --no-upgrade --no-install-recommends bubblewrap age curl git openssl ca-certificates e2fsprogs

paso "2. Usuario «fuzzlab», sin contraseña, sin consola y sin sudo"
if ! id fuzzlab > /dev/null 2>&1; then hacer useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin fuzzlab; fi
[ -z "$LECTOR" ] || hacer usermod -aG fuzzlab "$LECTOR"

paso "3. Volumen propio de $DISCO GB en /srv/fuzzlab: lo del laboratorio no puede llenar el disco del VPS"
hacer install -d -m 750 -o root -g fuzzlab /srv/fuzzlab
if [ ! -f /var/lib/fuzzlab.img ]; then
    hacer truncate -s "${DISCO}G" /var/lib/fuzzlab.img
    hacer chmod 600 /var/lib/fuzzlab.img
    hacer mkfs.ext4 -q -m 0 -L fuzzlab /var/lib/fuzzlab.img
fi
if ! grep -q '^/var/lib/fuzzlab.img ' /etc/fstab; then
    if [ "$VER" -eq 1 ]; then echo "    agregar a /etc/fstab: /var/lib/fuzzlab.img /srv/fuzzlab ext4 loop,nosuid,nodev,noexec,nofail 0 0"
    else echo '/var/lib/fuzzlab.img /srv/fuzzlab ext4 loop,nosuid,nodev,noexec,nofail 0 0' >> /etc/fstab; systemctl daemon-reload; fi
fi
mountpoint -q /srv/fuzzlab || hacer mount /srv/fuzzlab
hacer chown fuzzlab:fuzzlab /srv/fuzzlab
hacer chmod 750 /srv/fuzzlab
for d in fallas sesiones corpus cache estado; do hacer install -d -m 750 -o fuzzlab -g fuzzlab "/srv/fuzzlab/$d"; done

paso "4. Programas en /opt/fuzzlab (de root; el laboratorio no puede cambiarlos)"
hacer install -d -m 755 /opt/fuzzlab /opt/fuzzlab/bin /opt/fuzzlab/lib /opt/fuzzlab/motores /opt/cforge-objetivo
hacer install -m 755 "$AQUI"/lib/*.sh /opt/fuzzlab/lib/
hacer install -m 644 "$AQUI/lib/llave-cforge.pem" /opt/fuzzlab/lib/
hacer install -m 644 "$REPO"/objetivos/cforge/{ataques_stdlib,cruzadas,fugas}.cfv "$REPO/objetivos/cforge/mutar.awk" /opt/fuzzlab/motores/
hacer install -m 755 "$AQUI/bin/fuzzlab" /opt/fuzzlab/bin/fuzzlab
hacer ln -sfn /opt/fuzzlab/bin/fuzzlab /usr/local/bin/fuzzlab
if [ "$VER" -eq 1 ]; then echo "    generar el filtro seccomp en /opt/fuzzlab/lib/seccomp.bpf"
else bash "$AQUI/lib/seccomp.sh" > /opt/fuzzlab/lib/seccomp.bpf; chmod 644 /opt/fuzzlab/lib/seccomp.bpf; fi

paso "5. Copia de bubblewrap solo para el laboratorio, con su permiso de AppArmor"
hacer install -m 750 -o root -g fuzzlab /usr/bin/bwrap /opt/fuzzlab/bin/bwrap
hacer install -m 644 "$AQUI/sistema/apparmor-fuzzlab-bwrap" /etc/apparmor.d/fuzzlab-bwrap
hacer apparmor_parser -r /etc/apparmor.d/fuzzlab-bwrap

paso "6. GitHub CLI $GH_VERSION en /opt/fuzzlab (verifica Sigstore; sin cuenta ni token)"
if [ "$VER" -eq 1 ]; then t=/tmp/fuzzlab; else t=$(mktemp -d); trap 'rm -r -- "$t"' EXIT; fi
bajar "https://github.com/cli/cli/releases/download/v$GH_VERSION/gh_${GH_VERSION}_linux_amd64.tar.gz" "$t/gh.tar.gz" "$GH_SHA"
hacer tar -xzf "$t/gh.tar.gz" -C "$t" --strip-components=2 "gh_${GH_VERSION}_linux_amd64/bin/gh"
hacer install -m 755 "$t/gh" /opt/fuzzlab/bin/gh

paso "7. Herramientas del laboratorio, compiladas con C-Forge $CFORGE_HERRAMIENTA"
bajar "https://github.com/VemorisSoftware/cforge/releases/download/v$CFORGE_HERRAMIENTA/cforge-$CFORGE_HERRAMIENTA-linux-x64.tar.gz" "$t/cforge.tar.gz" "$CFORGE_SHA"
hacer mkdir -p "$t/cforge"
hacer tar -xzf "$t/cforge.tar.gz" -C "$t/cforge" --strip-components=1 --no-same-owner
for h in "$AQUI/herramientas/registro.cfv" "$REPO/objetivos/cforge/generador.cfv" "$REPO/objetivos/cforge/hilos.cfv"; do
    n=$(basename "$h" .cfv)
    hacer env CFORGE_STDLIB="$t/cforge/stdlib" "$t/cforge/cforge" build "$h" -o "$t/$n"
    hacer install -m 755 "$t/$n" "/opt/fuzzlab/bin/$n"
done

paso "8. Dos tareas chicas: saldo de CPU (cada minuto) y respaldo cifrado (diario, solo si lo configuras)"
hacer install -d -m 700 /etc/fuzzlab
hacer install -m 644 "$AQUI"/sistema/fuzzlab-*.{service,timer} /etc/systemd/system/
hacer systemctl daemon-reload
hacer systemctl enable --now fuzzlab-saldo.timer fuzzlab-respaldo.timer

paso "9. Objetivo: la última versión publicada de C-Forge, con sus tres verificaciones"
hacer /opt/fuzzlab/lib/objetivo.sh actualizar

paso "10. Prueba de la caja"
hacer /opt/fuzzlab/bin/fuzzlab probar-caja
echo
if [ "$VER" -eq 1 ]; then echo "Nada cambió: esto fue solo la lista de pasos."
else echo "✅ Instalado. Para empezar: fuzzlab atacar 10m"; [ -z "$LECTOR" ] || echo "   $LECTOR: cierra y abre tu sesión SSH una vez para leer las fallas sin sudo."; fi
