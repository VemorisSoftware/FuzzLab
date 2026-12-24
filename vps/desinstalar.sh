#!/bin/bash
# vps/desinstalar.sh — quita el Fuzz Lab del VPS. Uninstalls Fuzz Lab.
# Conserva las fallas (/var/lib/fuzzlab.img) y la configuración (/etc/fuzzlab):
# al final dice cómo borrarlas a mano.
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "córrelo con sudo" >&2; exit 1; }
timeout 150 systemctl stop fuzzlab-sesion 2>/dev/null
timeout 60 systemctl disable --now fuzzlab-saldo.timer fuzzlab-respaldo.timer 2>/dev/null
rm -f /etc/systemd/system/fuzzlab-saldo.service /etc/systemd/system/fuzzlab-saldo.timer /etc/systemd/system/fuzzlab-respaldo.service /etc/systemd/system/fuzzlab-respaldo.timer
if [ -f /etc/apparmor.d/fuzzlab-bwrap ]; then timeout 30 apparmor_parser -R /etc/apparmor.d/fuzzlab-bwrap; rm -f /etc/apparmor.d/fuzzlab-bwrap; fi
timeout 60 umount /srv/fuzzlab 2>/dev/null
sed -i '\#^/var/lib/fuzzlab.img #d' /etc/fstab
rm -f /usr/local/bin/fuzzlab
rm -rf /opt/fuzzlab /opt/cforge-objetivo
rmdir /srv/fuzzlab 2>/dev/null
userdel fuzzlab 2>/dev/null
systemctl daemon-reload
echo "✅ Quitado. Quedan tus fallas en /var/lib/fuzzlab.img y la configuración en /etc/fuzzlab."
echo "   Para borrarlas también (no se puede deshacer): sudo rm /var/lib/fuzzlab.img && sudo rm -r /etc/fuzzlab"
