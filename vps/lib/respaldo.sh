#!/bin/bash
# vps/lib/respaldo.sh — respaldo diario, cifrado con la llave pública de Javier.
# Daily backup encrypted to Javier's public key. Corre como root.
#   respaldo.sh [--solo-cifrar ARCHIVO]
#
# /etc/fuzzlab/respaldo.pub   llave pública de age (la privada, solo en su Mac)
# /etc/fuzzlab/r2.conf (600)  CUENTA, BUCKET, LLAVE_ID, LLAVE_SECRETA: un token
#                             de Cloudflare R2 limitado a ese bucket.
# Lo que sale del VPS ya va cifrado; R2 nunca ve las fallas en claro.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/comun.sh"
umask 077
CONF=${FUZZLAB_CONF:-/etc/fuzzlab}
[ -s "$CONF/respaldo.pub" ] || morir "falta $CONF/respaldo.pub (llave pública de age): ver la guía"
nombre=fuzzlab-$(date -u +%Y-%m-%d_%H%M%S).tar.gz.age
t=$(mktemp -d); trap 'rm -r -- "$t"' EXIT
timeout 600 tar -C "$RAIZ" -czf - fallas sesiones corpus | timeout 600 age -R "$CONF/respaldo.pub" -o "$t/$nombre"
if [ "${1:-}" = --solo-cifrar ]; then cp "$t/$nombre" "$2"; echo "Cifrado en $2"; exit 0; fi
[ -f "$CONF/r2.conf" ] || morir "falta $CONF/r2.conf: ver la guía"
[ "$(stat -c %a "$CONF/r2.conf")" = 600 ] || morir "$CONF/r2.conf debe tener permisos 600"
cuenta=$(valor "$CONF/r2.conf" CUENTA); bucket=$(valor "$CONF/r2.conf" BUCKET)
[[ "$cuenta" =~ ^[0-9a-f]{32}$ ]] && [[ "$bucket" =~ ^[a-z0-9-]{3,63}$ ]] || morir "CUENTA o BUCKET no válidos"
# La llave va por la entrada estándar: no aparece en la lista de procesos.
printf 'user = "%s:%s"\n' "$(valor "$CONF/r2.conf" LLAVE_ID)" "$(valor "$CONF/r2.conf" LLAVE_SECRETA)" \
    | timeout 900 curl -fsS --proto '=https' -K - --aws-sigv4 "aws:amz:auto:s3" -T "$t/$nombre" "https://$cuenta.r2.cloudflarestorage.com/$bucket/$nombre" \
    || morir "no se pudo subir el respaldo"
echo "✅ Respaldo cifrado subido: $nombre ($(du -h "$t/$nombre" | cut -f1))"
