#!/bin/bash
# vps/lib/trabajador.sh ID — ataca en tandas hasta que termina la sesión.
# Worker: runs engine batches until the session ends.
. "$(dirname "$(readlink -f "$0")")/comun.sh"
. "$LIB/caja.sh"; . "$LIB/fallas.sh"; . "$LIB/motores.sh"
ID=$1
W=$CORRIDA/w$ID; mkdir -p "$W"
SAL=$W/sal; ERR=$W/err; EXTRA=$W/extra
RANDOM=$(( ($(ahora) + ID * 7919) % 32768 ))
declare -A N
trap 'exit 0' TERM

# Más tiempo a los motores que encuentran fallas o cobertura: el peso de cada
# uno es (premio + 1) / (segundos + 20), con un mínimo del 4 % para todos.
elegir_motor() {
    awk -v lista="$MOTORES" -v dir="$CORRIDA" -v azar="$RANDOM" '
        BEGIN {
            n = split(lista, M, " ")
            for (i = 1; i <= n; i++) {
                if ((getline x < (dir "/agotado/" M[i])) >= 0) { p[i] = 0; continue }
                f = dir "/puntaje/" M[i]; s = 0; q = 0
                while ((getline l < f) > 0) { split(l, a, " "); s += a[1]; q += a[2] }
                p[i] = (q + 1) / (s + 20)
                if (M[i] == "regresiones") p[i] *= 4       # lo conocido, primero
                t += p[i]
            }
            for (i = 1; i <= n; i++) if (p[i] > 0) { p[i] = p[i] / t; if (p[i] < 0.04) p[i] = 0.04; u += p[i] }
            r = azar / 32768 * u
            for (i = 1; i <= n; i++) { r -= p[i]; if (p[i] > 0 && r <= 0) { print M[i]; exit } }
            print "mutaciones"
        }'
}

while seguir; do
    # El freno decide cuántos trabajadores pueden lanzar casos ahora.
    if [ "$ID" -gt "$(cat "$CORRIDA/activos" 2>/dev/null || echo 0)" ]; then sleep 1; continue; fi
    m=$(elegir_motor); CASOS=0; PREMIO=0; inicio=$EPOCHSECONDS
    "motor_$m"
    echo "$(( EPOCHSECONDS - inicio )) $PREMIO" >> "$CORRIDA/puntaje/$m"
    N[$m]=$(( ${N[$m]:-0} + CASOS ))
    for m in "${!N[@]}"; do echo "$m ${N[$m]}"; done > "$W/cuentas.n" && mv "$W/cuentas.n" "$CORRIDA/cuentas/$ID"
done
