#!/bin/bash
# vps/pruebas/instalado.sh — prueba completa sobre una instalación real.
# End-to-end test on a real install. Pensado para una máquina desechable (CI):
# usa una versión falsa de C-Forge y cambia la llave un momento.
# Solo imprime conteos: este repo es público y las fallas son privadas.
set -uo pipefail
[ "$(id -u)" -eq 0 ] && [ "${FUZZLAB_MAQUINA_DESECHABLE:-}" = si ] || { echo "solo para una máquina desechable" >&2; exit 1; }
R=/srv/fuzzlab; O=/opt/cforge-objetivo; malas=0
bien() { if [ "$1" -eq 0 ]; then echo "✅ $2"; else echo "❌ $2"; malas=1; fi; }
esperar_fin() { for _ in $(seq 1 "$1"); do systemctl is-active --quiet fuzzlab-sesion || [ "$(systemctl is-active fuzzlab-sesion)" = deactivating ] || return 0; sleep 1; done; return 1; }
ultima() { ls $R/sesiones | tail -1; }
dato() { sed -n "s/^$1\t//p" "$R/sesiones/$(ultima)/datos.tsv"; }

echo "── Permisos"
[ "$(stat -c '%U:%G %a' $R/fallas)" = "fuzzlab:fuzzlab 750" ]; bien $? "las fallas solo las leen fuzzlab y su grupo"
! sudo -u nobody ls $R/fallas > /dev/null 2>&1; bien $? "otro usuario no puede ver las fallas"
! sudo -u fuzzlab sudo -n true 2> /dev/null; bien $? "fuzzlab no tiene sudo"
! sudo -u fuzzlab sh -c 'echo x >> /opt/fuzzlab/lib/caja.sh' 2> /dev/null; bien $? "fuzzlab no puede cambiar sus programas"
! sudo -u fuzzlab touch $O/x 2> /dev/null; bien $? "fuzzlab no puede cambiar el objetivo"
! sudo -u nobody /opt/fuzzlab/bin/bwrap --version > /dev/null 2>&1; bien $? "la copia de bubblewrap es solo para fuzzlab"
[ "$(sysctl -n kernel.apparmor_restrict_unprivileged_userns)" = 1 ]; bien $? "la protección general de Ubuntu sigue activa"

echo "── Verificación del objetivo"
v=$(basename "$(readlink -f $O/actual)")
grep -q '^firmas=SHA-256, RSA-4096, Sigstore' $O/actual/VERIFICADO; bien $? "la $v pasó las tres verificaciones"
mv "$O/$v" "$O/guardada"; cp /opt/fuzzlab/lib/llave-cforge.pem /tmp/llave.bien
openssl genrsa 4096 2> /dev/null | openssl rsa -pubout -out /opt/fuzzlab/lib/llave-cforge.pem 2> /dev/null
! /opt/fuzzlab/lib/objetivo.sh instalar "$v" > /tmp/o 2>&1 && grep -q 'firma RSA' /tmp/o && [ ! -e "$O/$v" ]; bien $? "con otra llave RSA no se instala"
cp /tmp/llave.bien /opt/fuzzlab/lib/llave-cforge.pem
sed -i 's#workflows/release.yml#workflows/otro.yml#' /opt/fuzzlab/lib/objetivo.sh
! /opt/fuzzlab/lib/objetivo.sh instalar "$v" > /tmp/o 2>&1 && grep -q 'Sigstore no verificó' /tmp/o && [ ! -e "$O/$v" ]; bien $? "si la firmó otro workflow, Sigstore la rechaza"
sed -i 's#workflows/otro.yml#workflows/release.yml#' /opt/fuzzlab/lib/objetivo.sh
mv "$O/guardada" "$O/$v"
[ -z "$(ls -d $O/.entrante-* 2> /dev/null)" ]; bien $? "no quedan descargas a medias"

echo "── Sesión cortada con «fuzzlab parar»"
timeout 700 fuzzlab atacar 10m --cpu 80 --sin-ia; bien $? "empieza"
for _ in $(seq 1 90); do [ "$(sed -n 's/^fase=//p' /run/fuzzlab/vivo 2> /dev/null)" = atacando ] && break; sleep 1; done
! timeout 60 fuzzlab atacar 1m > /tmp/o 2>&1 && grep -q 'ya hay una sesión' /tmp/o; bien $? "no deja empezar otra a la vez"
[ "$(systemctl is-enabled fuzzlab-sesion 2> /dev/null)" = transient ]; bien $? "es transitoria: no vuelve sola si se reinicia el VPS"
sleep 75; fuzzlab estado --una-vez
[ "$(sed -n 's/^cpu=//p' /run/fuzzlab/vivo)" -le 82 ]; bien $? "respeta el tope de CPU"
t0=$(date +%s); timeout 200 fuzzlab parar; bien $? "para"
echo "   tardó $(( $(date +%s) - t0 )) s en cerrar"
sleep 1; [ "$(pgrep -c -u fuzzlab)" -eq 0 ]; bien $? "no queda ningún proceso"
[ ! -e /run/fuzzlab ] && [ -z "$(ls -d /sys/fs/cgroup/system.slice/fuzzlab-sesion* 2> /dev/null)" ]; bien $? "no quedan archivos temporales ni cgroups"
s=$R/sesiones/$(ultima); [ -s "$s/REPORTE.md" ] && [ -s "$s/REPORTE.en.md" ] && [ -s "$s/sesion.json" ]; bien $? "hay reporte en español y en inglés"
[ "$(dato termino)" = "fuzzlab parar" ]; bien $? "el reporte dice que se cortó a mano"
[ "$(dato casos)" -gt 200 ]; bien $? "corrió $(dato casos) casos ($(dato casos_por_minuto) por minuto)"
[ "$(dato cobertura)" -gt 1000 ]; bien $? "cobertura del compilador: $(dato cobertura) de $(dato puntos) bloques"
[ ! -s "$s/trabajadores.log" ]; bien $? "los trabajadores no dieron errores internos"
[ -s "$s/trabajadores.log" ] && sort "$s/trabajadores.log" | uniq -c | sort -rn | head -8
reales=$(ls -d $R/fallas/FL-* 2> /dev/null | wc -l)

echo "── Falla plantada: un C-Forge falso que se cae"
cp -r "$O/$v" "$O/0.0.1"; mv "$O/0.0.1/cforge" "$O/0.0.1/cforge.real"
cat > "$O/0.0.1/cforge" <<'F'
#!/bin/sh
for a in "$@"; do case "$a" in *.cfv) if grep -q 'retornar' "$a" 2>/dev/null && grep -q 'mientras' "$a"; then echo "[C-Forge] falla plantada" >&2; kill -SEGV $$; fi ;; esac; done
exec /cf/cforge.real "$@"
F
chmod 755 "$O/0.0.1/cforge"; sed -i 's/^version=.*/version=0.0.1/' "$O/0.0.1/VERIFICADO"; ln -sfn "$O/0.0.1" "$O/actual"
cp -a "$R/cache/$v" "$R/cache/0.0.1"      # los motores ya compilados con el C-Forge real
timeout 60 fuzzlab atacar 1m --sin-actualizar > /dev/null; esperar_fin 240; bien $? "termina sola al cumplirse el tiempo"
[ "$(dato termino)" = "tiempo cumplido" ] && [ "$(dato segundos)" -le 66 ]; bien $? "duró $(dato segundos) s"
n=$(( $(ls -d $R/fallas/FL-* 2> /dev/null | wc -l) - reales )); [ "$n" -gt 0 ]; bien $? "encontró la falla plantada ($n variantes)"
id=$(grep -l 'plantada' $R/fallas/FL-*/errores.txt | head -1 | xargs dirname | xargs basename)
[ -s "$R/fallas/$id/falla.json" ] && [ -s "$R/fallas/$id/falla.md" ] && grep -q "$id" $R/fallas/resumen.md; bien $? "tiene su ficha y está en el índice"
timeout 200 fuzzlab reproducir "$id" 2>&1 | grep 'Sigue fallando (3 de 3)' > /dev/null; bien $? "«reproducir» la repite 3 de 3"
ln -sfn "$O/$v" "$O/actual"
timeout 200 fuzzlab reproducir "$id" 2>&1 | grep 'Ya no falla' > /dev/null; bien $? "con el C-Forge real ya no falla"
timeout 60 fuzzlab atacar 1m --sin-actualizar > /dev/null; esperar_fin 240
grep -q '^estado	arreglada' "$R/fallas/$id/datos.tsv" || grep -q arreglada "$R/sesiones/$(ultima)/regresiones.tsv"; bien $? "la sesión siguiente la marca como arreglada"

echo "── Corte brusco del proceso principal"
timeout 60 fuzzlab atacar 5m --sin-actualizar > /dev/null; sleep 25
systemctl kill --signal=KILL --kill-whom=main fuzzlab-sesion; sleep 8
[ "$(pgrep -c -u fuzzlab)" -eq 0 ] && [ -s "$R/sesiones/$(ultima)/REPORTE.md" ]; bien $? "igual deja reporte y ningún proceso"

echo "── Respaldo cifrado"
age-keygen -o /tmp/llave-age 2> /dev/null; age-keygen -y /tmp/llave-age > /etc/fuzzlab/respaldo.pub
/opt/fuzzlab/lib/respaldo.sh --solo-cifrar /tmp/r.age > /dev/null && ! tar -tzf /tmp/r.age > /dev/null 2>&1 && age -d -i /tmp/llave-age /tmp/r.age | tar -tz | grep 'fallas/resumen.md' > /dev/null; bien $? "se cifra, y solo se abre con la llave privada"
! /opt/fuzzlab/lib/respaldo.sh > /tmp/o 2>&1 && grep -q 'r2.conf' /tmp/o; bien $? "sin R2 configurado no sube nada"
fuzzlab saldo; bien $? "muestra el saldo estimado"
exit $malas
