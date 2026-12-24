#!/bin/bash
# vps/lib/instrumentar.sh FUENTE DESTINO — copia del compilador de C-Forge con
# un marcador en cada bloque (función, si, mientras, sino). No toca la fuente.
# Copy of the C-Forge compiler with a marker in every block.
# Deja DESTINO/mapa.tsv (número → archivo:línea) y DESTINO/archivos.
set -euo pipefail
F=$1; D=$2
mkdir -p "$D"; cp -r "$F/runtime" "$F/bootstrap" "$F/herramientas" "$F/Makefile" "$D/"
rm -rf "$D/bootstrap/semilla"
# La lista y el orden de los archivos los da el Makefile de esa versión.
sed -e ':a' -e '/\\$/{N;s/\\\n[ \t]*/ /;ba' -e '}' "$F/Makefile" | awk '
    /^[A-Z_]+ *:?= / { k = $1; sub(/:?=$/, "", k); v = $0; sub(/^[A-Z_]+ *:?= */, "", v); if (!(k in V)) V[k] = v }
    END {
        t = V["FUENTES_CFORGE"]
        for (n = 0; n < 50 && match(t, /\$\([A-Z_]+\)/); n++)
            t = substr(t, 1, RSTART - 1) V[substr(t, RSTART + 2, RLENGTH - 3)] substr(t, RSTART + RLENGTH)
        n = split(t, L, " "); for (i = 1; i <= n; i++) if (L[i] ~ /\.cfv$/) print L[i]
    }' > "$D/archivos.base"
[ -s "$D/archivos.base" ] || { echo "instrumentar: no se pudo leer la lista de archivos" >&2; exit 1; }
cd "$D"; : > mapa.tsv; n=0
while read -r f; do
    case "$f" in
        */embebido.cfv|*/terminal.cfv) continue ;;
        bootstrap/*)
            awk -v n="$n" -v f="$f" '{print} /^ *(funcion|si|mientras|\} sino).*\{ *$/ && !/"[^"]*\{ *$/ {n++; printf "fz_marca(%d)\n", n; print n "\t" f ":" NR >> "mapa.tsv"}' "$f" > .t
            mv .t "$f"; n=$(wc -l < mapa.tsv) ;;
    esac
done < archivos.base
cat > fz.cfv <<'C'
funcion fz_marca(n) {
    si (mem_global(57) == 0) { cobertura_iniciar_ruta("/t/cov.txt") }
    cobertura_marcar(n)
    retornar 0
}
C
sed -i 's/^funcion sys_salir(codigo) {/&\n    cobertura_volcar_si_hay()/' runtime/sys_linux.cfv
u=$(grep -n '^}' bootstrap/nativo/cforge_cli.cfv | tail -1 | cut -d: -f1)
sed -i "${u}i cobertura_volcar_si_hay()" bootstrap/nativo/cforge_cli.cfv
sed 's#^runtime/f64.cfv$#&\nfz.cfv#' archivos.base > archivos
[ "$n" -gt 1000 ] || { echo "instrumentar: solo $n puntos; el código cambió de forma" >&2; exit 1; }
echo "$n"
