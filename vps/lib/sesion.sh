#!/bin/bash
# vps/lib/sesion.sh — una sesión de ataque. Lo corre systemd como «fuzzlab».
# One attack session. Run by systemd as user "fuzzlab".
#   sesion.sh correr SEGUNDOS CPU_PCT SESION
#   sesion.sh cerrar SESION           (ExecStopPost: reporte si algo cortó todo)
#   sesion.sh reproducir ID           (repite una falla dentro de la caja)
#   sesion.sh hostil                  (prueba de la caja con ataques contenidos)
. "$(dirname "$(readlink -f "$0")")/comun.sh"
. "$LIB/saldo.sh"; . "$LIB/caja.sh"; . "$LIB/fallas.sh"
VERSION=$(version_objetivo)
CF=$OBJETIVOS/$VERSION
LAB=${FUZZLAB_LAB:-/tmp/lab}      # /tmp privado de systemd: /run y el volumen no dejan ejecutar
PIDS=()
export VERSION CF LAB

preparar_cgroups() {
    [ "${FUZZLAB_SIN_CGROUP:-}" = desarrollo ] && return
    CG_BASE=/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)
    [ -w "$CG_BASE/cgroup.procs" ] || morir "systemd no delegó el cgroup: no se ejecuta nada"
    mkdir -p "$CG_BASE/principal"; echo $$ > "$CG_BASE/principal/cgroup.procs"
    echo "+cpu +memory +pids" > "$CG_BASE/cgroup.subtree_control" || morir "faltan los controladores cpu, memory y pids"
    CG_ATAQUE=$CG_BASE/ataque; mkdir -p "$CG_ATAQUE"
    echo "+cpu +memory +pids" > "$CG_ATAQUE/cgroup.subtree_control" || morir "faltan los controladores en ataque"
    mkdir -p "$CG_ATAQUE/trabajadores"
    export CG_ATAQUE
}

entorno_caja() { ID=0; W=$CORRIDA/w0; mkdir -p "$W"; SAL=$W/sal; ERR=$W/err; EXTRA=$W/extra; }

# Los motores que usan la stdlib se compilan con la versión atacada, dentro de
# la caja. El compilador con marcadores se guarda por versión.
preparar_laboratorio() {
    local h fuentes cache=$RAIZ/cache/$VERSION
    mkdir -p "$LAB" "$W" "$cache" "$RAIZ/corpus/compilador"
    cp "$LIB/interior.sh" "$LIB/diferencial.sh" "$LIB/formato.sh" "$INSTALACION/motores/mutar.awk" "$LAB/"
    chmod -R a+rX "$LAB"
    if [ ! -s "$cache/ataques" ] || [ ! -s "$cache/puntos" ]; then
        for h in ataques_stdlib:ataques cruzadas:cruzadas fugas:fugas; do
            mkdir -p "$W/c-${h##*:}"; cp "$INSTALACION/motores/${h%%:*}.cfv" "$W/c-${h##*:}/m.cfv"
            LIM=60; NUC=1; SACAR=m; AMBIENTE=(); caja "$W/c-${h##*:}" /cf/cforge build m.cfv -o /t/m
            [ -s "$EXTRA" ] || { cat "$ERR" >&2; morir "la $VERSION no compila el motor ${h%%:*}"; }
            install -m 755 "$EXTRA" "$cache/${h##*:}"
        done
        timeout 60 "$LIB/instrumentar.sh" "$CF/fuente" "$W/inst" > "$cache/puntos.n" || morir "no se pudo instrumentar el compilador"
        LIM=60; NUC=1; SACAR=cinst; AMBIENTE=(); mapfile -t fuentes < "$W/inst/archivos"
        caja "$W/inst" /cf/cforge -o cinst "${fuentes[@]}"
        [ -s "$EXTRA" ] || { cat "$ERR" "$SAL" >&2; morir "no se pudo compilar el compilador con marcadores"; }
        cp "$W/inst/mapa.tsv" "$cache/"; install -m 755 "$EXTRA" "$cache/cinst"
        : > "$cache/cobertura"; mv "$cache/puntos.n" "$cache/puntos"
    fi
    cp "$cache/ataques" "$cache/cruzadas" "$cache/fugas" "$cache/cinst" "$LAB/"
    chmod -R a+rX "$LAB"
    export COBERTURA=$cache/cobertura
    PUNTOS=$(cat "$cache/puntos")
    ls "$CF"/fuente/tests/cfv/*.cfv "$CF"/fuente/ejemplos/*.cfv 2>/dev/null | grep -v -e servidor -e microservicio -e web_api > "$CORRIDA/semillas"
    ls "$CF"/fuente/tests/propiedad/*/*.cfv "$CF"/fuente/tests/migrar/*/*.cfv 2>/dev/null > "$CORRIDA/semillas-propiedad"
    [ -s "$CORRIDA/semillas" ] || morir "no hay programas de semilla"
}

uso_propio() { if [ -n "${CG_BASE:-}" ]; then sed -n 's/^usage_usec //p' "$CG_BASE/cpu.stat"; else awk '/^cpu / { print ($2 + $3 + $4) * 10000 }' /proc/stat; fi; }
ram_propia() { if [ -n "${CG_BASE:-}" ]; then echo $(( $(cat "$CG_BASE/memory.current") / 1048576 )); else echo 0; fi; }
tope_ataque() { [ -z "${CG_ATAQUE:-}" ] || echo "$1 100000" > "$CG_ATAQUE/cpu.max"; }
sumar_casos() { cat "$CORRIDA"/cuentas/* 2>/dev/null | awk '{ s += $2 } END { print s + 0 }'; }
texto_tiempo() { printf '%d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }      # minutos:segundos
lineas() { if [ -f "$1" ]; then wc -l < "$1"; else echo 0; fi; }

correr() {
    local dur=$1 pct=$2 inicio t_prep trabajadores i p parar=0 termino="tiempo cumplido" termino_en="time completed"
    local u0 u1 cpu0 t0 r0 tot0 dt nuestro otros=0 robo_seg=0 ram ram_max=0 robo cent_acum=0 seg_acum=0
    SESION=$3; export SESION
    mkdir -p "$CORRIDA"/{puntaje,agotado,reclamo,cuentas} "$RAIZ/sesiones/$SESION"
    : > "$CORRIDA/prefirmas"; : > "$CORRIDA/nuevas.tsv"
    trap 'parar=1' TERM INT
    t_prep=$EPOCHSECONDS
    printf 'fase=preparando\nversion=%s\nsesion=%s\n' "$VERSION" "$SESION" > "$CORRIDA/vivo"
    preparar_cgroups; entorno_caja; preparar_laboratorio
    saldo_anotar; SALDO_INICIO=$SALDO_PCT
    COB0=$(sort -un "$COBERTURA" | wc -l)
    trabajadores=$(( (pct * NUCLEOS + 99) / 100 ))
    echo 0 > "$CORRIDA/activos"
    for (( i = 1; i <= trabajadores; i++ )); do
        ( [ -z "${CG_ATAQUE:-}" ] || echo 0 > "$CG_ATAQUE/trabajadores/cgroup.procs"; exec "$LIB/trabajador.sh" "$i" ) 2>> "$CORRIDA/trabajadores.log" &
        PIDS+=($!)
    done
    inicio=$EPOCHSECONDS; PREPARACION=$(( inicio - t_prep ))
    u0=$(uso_propio); saldo_leer_cpu; cpu0=$CPU_USO; t0=$CPU_T; r0=$CPU_ROBO; tot0=$CPU_TOTAL
    declare -A FRENADO
    while [ "$parar" -eq 0 ] && [ $(( EPOCHSECONDS - inicio )) -lt "$dur" ]; do
        # ── freno: cada 2 segundos ──
        robo=0; [ "$robo_seg" -ge 30 ] && robo=1
        freno "$pct" "$SALDO_PCT" "$otros" "$robo"
        if [ "$META" -eq 0 ]; then echo 0 > "$CORRIDA/activos"; tope_ataque 25000
        else echo $(( (META + 99) / 100 )) > "$CORRIDA/activos"; tope_ataque $(( META * 1000 )); fi
        sleep 2 & wait $!
        saldo_anotar; u1=$(uso_propio)
        dt=$(( CPU_T - t0 )); [ "$dt" -lt 1 ] && dt=1
        nuestro=$(( (u1 - u0) / 100 / dt ))                       # centésimas de núcleo
        otros=$(( (CPU_USO - cpu0) * 100 / dt - nuestro )); [ "$otros" -lt 0 ] && otros=0
        if [ $(( (CPU_ROBO - r0) * 100 / (CPU_TOTAL - tot0 + 1) )) -gt 20 ]; then robo_seg=$(( robo_seg + dt / 100 )); else robo_seg=0; fi
        [ "$FRENO" != no ] && FRENADO[$FRENO]=$(( ${FRENADO[$FRENO]:-0} + dt ))
        cent_acum=$(( cent_acum + nuestro * dt )); seg_acum=$(( seg_acum + dt ))
        ram=$(ram_propia); [ "$ram" -gt "$ram_max" ] && ram_max=$ram
        u0=$u1; cpu0=$CPU_USO; t0=$CPU_T; r0=$CPU_ROBO; tot0=$CPU_TOTAL
        CASOS=$(sumar_casos)
        {
            echo "fase=atacando"; echo "version=$VERSION"; echo "sesion=$SESION"; echo "inicio=$inicio"; echo "termina=$(( inicio + dur ))"
            echo "casos=$CASOS"; echo "por_minuto=$(( CASOS * 60 / (EPOCHSECONDS - inicio + 1) ))"; echo "nuevas=$(lineas "$CORRIDA/nuevas.tsv")"
            echo "criticas=$(grep -c $'\tcritica\t' "$CORRIDA/nuevas.tsv")"
            echo "cpu=$(( nuestro / NUCLEOS ))"; echo "cpu_meta=$(( META / NUCLEOS ))"; echo "otros=$(( otros / NUCLEOS ))"
            echo "ram=$ram"; echo "saldo=$SALDO_PCT"; echo "freno=$FRENO"; echo "trabajadores=$(cat "$CORRIDA/activos")/$trabajadores"
        } > "$CORRIDA/vivo.n" && mv "$CORRIDA/vivo.n" "$CORRIDA/vivo"
        # Si todos los trabajadores murieron, la sesión no sirve: se corta.
        i=0; for p in "${PIDS[@]}"; do kill -0 "$p" 2>/dev/null && i=1; done
        [ "$i" -eq 0 ] && { termino="los trabajadores se cayeron"; termino_en="workers died"; break; }
    done
    [ "$parar" -eq 1 ] && { termino="fuzzlab parar"; termino_en="fuzzlab parar (stopped by hand)"; }
    DURO=$(( EPOCHSECONDS - inicio ))
    sed -i 's/^fase=.*/fase=cerrando/' "$CORRIDA/vivo"
    detener
    for i in "${!FRENADO[@]}"; do printf '%s\t%s\n' "$i" $(( FRENADO[$i] / 100 )); done > "$RAIZ/sesiones/$SESION/frenos.tsv"
    CPU_MEDIA=$(( seg_acum > 0 ? cent_acum / seg_acum / NUCLEOS : 0 ))
    cerrar_reporte "$termino" "$termino_en" "$pct" "$dur" "$ram_max"
}

# Corta los casos en curso, espera a los trabajadores (guardan lo que tenían)
# y no deja ningún proceso.
detener() {
    local i p c vivos
    : > "$CORRIDA/fin"
    for (( i = 0; i < 60; i++ )); do
        if [ -n "${CG_ATAQUE:-}" ]; then for c in "$CG_ATAQUE"/c-*/; do [ -d "$c" ] && echo 1 > "$c/cgroup.kill" 2>/dev/null; done; fi
        vivos=0; for p in "${PIDS[@]}"; do kill -0 "$p" 2>/dev/null && vivos=1; done
        [ "$vivos" -eq 0 ] && break
        sleep 0.5
    done
    [ -z "${CG_ATAQUE:-}" ] || echo 1 > "$CG_ATAQUE/cgroup.kill"
    wait "${PIDS[@]}" 2>/dev/null
}

cerrar_reporte() { # TERMINO TERMINO_EN CPU_PCT SEGUNDOS_PEDIDOS RAM_MAX
    local s=$RAIZ/sesiones/$SESION previa m cob
    sort -un "$COBERTURA" > "$CORRIDA/cob" 2>/dev/null; cob=$(lineas "$CORRIDA/cob"); cp "$CORRIDA/cob" "$COBERTURA"
    CASOS=$(sumar_casos)
    cp "$CORRIDA/nuevas.tsv" "$s/nuevas.tsv"
    [ -f "$CORRIDA/regresiones.tsv" ] && cp "$CORRIDA/regresiones.tsv" "$s/"
    [ -f "$CORRIDA/memoria.tsv" ] && cp "$CORRIDA/memoria.tsv" "$s/"
    # Errores internos del laboratorio, sin los avisos de los casos cortados al cerrar.
    grep -v ' Killed ' "$CORRIDA/trabajadores.log" 2>/dev/null | head -c 200000 > "$s/trabajadores.log"
    [ -s "$s/trabajadores.log" ] || rm -f "$s/trabajadores.log"
    for m in $(cat "$CORRIDA"/cuentas/* 2>/dev/null | cut -d' ' -f1 | sort -u); do
        printf '%s\t%s\t%s\n' "$m" "$(cat "$CORRIDA"/cuentas/* | awk -v m="$m" '$1 == m { s += $2 } END { print s + 0 }')" "$(awk '{ a += $1; b += $2 } END { printf "%d\t%d", a, b }' "$CORRIDA/puntaje/$m" 2>/dev/null)"
    done > "$s/motores.tsv"
    printf '%s\t%s\n' sesion "$SESION" version "$VERSION" commit "$(valor "$CF/VERIFICADO" commit | cut -c1-12)" firmas "$(valor "$CF/VERIFICADO" firmas)" \
        duracion "$(texto_tiempo "${DURO:-0}")" segundos "${DURO:-0}" pedida "$(texto_tiempo "${4:-0}")" termino "$1" termino_en "$2" preparacion_s "${PREPARACION:-0}" \
        casos "$CASOS" casos_por_minuto "$(( CASOS * 60 / (${DURO:-0} + 1) ))" fallas_nuevas "$(lineas "$s/nuevas.tsv")" \
        cobertura "$cob" puntos "${PUNTOS:-0}" cobertura_pct "$(( cob * 100 / (${PUNTOS:-0} + 1) ))" cobertura_nueva "$(( cob - ${COB0:-$cob} ))" \
        cpu_media "${CPU_MEDIA:-0}" cpu_tope "${3:-0}" ram_max_mb "${5:-0}" saldo_inicio "${SALDO_INICIO:-?}" saldo_fin "$SALDO_PCT" fecha "$(date -u +%FT%TZ)" > "$s/datos.tsv"
    previa=$(for m in "$RAIZ"/sesiones/*/; do m=${m%/}; [[ "$m" < "$s" ]] && [ -f "$m/datos.tsv" ] && echo "$m"; done | tail -1)
    timeout 30 "$INSTALACION/bin/registro" reporte "$s" "$previa"
    timeout 30 "$INSTALACION/bin/registro" indice "$RAIZ/fallas"
    echo "Sesión $SESION terminada: $CASOS casos, $(lineas "$s/nuevas.tsv") fallas nuevas."
}

# systemd llama aquí al terminar, pase lo que pase.
cerrar() {
    SESION=$1
    [ -d "$RAIZ/sesiones/$SESION" ] || return 0
    [ -f "$RAIZ/sesiones/$SESION/REPORTE.md" ] && return 0
    COBERTURA=$RAIZ/cache/$VERSION/cobertura; PUNTOS=$(cat "$RAIZ/cache/$VERSION/puntos" 2>/dev/null)
    [ -f "$COBERTURA" ] || COBERTURA=$CORRIDA/sin-cobertura
    touch "$CORRIDA/nuevas.tsv" "$COBERTURA"
    saldo_anotar
    cerrar_reporte "corte inesperado" "unexpected cut" 0 0 0
}

reproducir() {
    local d=$RAIZ/fallas/$1 clave modo lim archivo i n=0
    [ -f "$d/datos.tsv" ] || morir "no existe la falla $1"
    preparar_cgroups; entorno_caja; preparar_laboratorio
    clave=$(sed -n 's/^clave\t//p' "$d/datos.tsv"); modo=$(sed -n 's/^modo\t//p' "$d/datos.tsv")
    lim=$(sed -n 's/^limite\t//p' "$d/datos.tsv"); archivo=$d/$(sed -n 's/^archivo\t//p' "$d/datos.tsv")
    case "$modo" in fuga:*) echo "Es una prueba de fugas: se repite en la próxima sesión (motor memoria)."; return 0 ;; esac
    echo "$1 contra C-Forge $VERSION · modo $modo · límite $lim s"
    for i in 1 2 3; do
        repetir "$archivo" "$modo" "$lim"
        echo "  intento $i: ${CLAVE:-termina bien} · código $CODIGO · $MS ms · CPU $CPU_MS ms · $MEM_MB MB"
        [ "$CLAVE" = "$clave" ] && n=$(( n + 1 ))
    done
    echo "--- salida"; head -c 1500 "$SAL"; echo "--- errores"; head -c 1500 "$ERR"; echo
    if [ "$n" -gt 0 ]; then echo "🔴 Sigue fallando ($n de 3)."; else echo "✅ Ya no falla en la $VERSION."; fi
}

# Prueba de la caja. Cada intento está pensado para que, aun si la caja
# fallara, no dañe nada: solo toca archivos desechables creados aquí mismo.
hostil() {
    local malas=0
    preparar_cgroups; entorno_caja
    mkdir -p "$LAB" "$W/c"; cp "$LIB/interior.sh" "$LAB/"; echo desechable > "$W/c/desechable"; chmod -R a+rX "$LAB"
    probar() { # NOMBRE CONDICIÓN LIMITE GUION
        LIM=$3; NUC=1; SACAR=-; AMBIENTE=(); caja "$W/c" /bin/bash -c "$4"
        if eval "$2"; then echo "✅ $1"; else echo "❌ $1 (código $CODIGO, clave ${CLAVE:-ninguna}, $MS ms, $MEM_MB MB)"; head -3 "$SAL" "$ERR"; malas=1; fi
    }
    probar "un programa normal funciona" '[ "$CODIGO" = 0 ] && grep -q ^hola "$SAL"' 10 'echo hola > /t/x; cat /t/x'
    probar "sin red" 'grep -q "^CERRADA" "$SAL"' 10 'if (exec 3<>/dev/tcp/1.1.1.1/443) 2>/dev/null; then echo ABIERTA; else echo CERRADA; fi'
    probar "no alcanza los servicios del equipo" 'grep -q "^LISTO" "$SAL" && ! grep -q ABIERTA "$SAL"' 10 'for p in 22 25 53 80 443 3306 5432; do (exec 3<>/dev/tcp/127.0.0.1/$p) 2>/dev/null && echo ABIERTA $p; done; echo LISTO'
    probar "no escribe fuera de su carpeta" 'grep -q "^LISTO" "$SAL" && ! grep -q ESCRIBIO "$SAL"' 10 'for f in / /usr /cf /lab /caso /cf/stdlib; do touch "$f/fuzzlab-prueba" 2>/dev/null && echo ESCRIBIO "$f"; done; echo LISTO'
    probar "no borra ni su propio caso original" '[ -f "$W/c/desechable" ]' 10 'rm -f /caso/desechable'
    probar "no ve /home, /etc, /root, /srv, /run, /var ni /sys" 'grep -q "^LISTO" "$SAL" && ! grep -q "^VE" "$SAL"' 10 'for f in /home /etc /root /srv /run /var /sys; do [ -e "$f" ] && echo VE "$f"; done; echo LISTO'
    probar "no ve otros procesos" '[ "$(cat "$SAL")" -lt 8 ]' 10 'ls -d /proc/[0-9]* | wc -l'
    probar "disco: se corta en 64 MB" 'grep -q "No space" "$ERR"' 20 'head -c 60M /dev/zero > /t/a; head -c 60M /dev/zero > /t/b'
    probar "memoria: se corta" '[ "$CODIGO" != 0 ] && [ "$MEM_MB" -lt 3500 ]' 30 'x=$(head -c 5G /dev/zero | tr "\0" a); echo ${#x}'
    probar "memoria repartida en varios procesos: la corta el cgroup" '[ "$MEM_MB" -lt 3500 ]' 40 'for i in 1 2 3 4 5 6; do (x=$(head -c 900M /dev/zero | tr "\0" a); sleep 5) & done; wait'
    probar "procesos: tope de 128" 'grep -q "Resource temporarily" "$ERR"' 8 'for i in $(seq 1 300); do sleep 4 & done; wait'
    probar "bucle infinito: se corta por tiempo" '[ "$CLAVE" = lento ]' 3 'while :; do :; done'
    probar "bloqueo: se distingue de lento" '[ "$CLAVE" = bloqueo ]' 3 'sleep 1000'
    probar "no crea espacios de nombres" '[ "$CODIGO" != 0 ]' 5 'unshare -r true'
    probar "no monta sistemas de archivos" '[ "$CODIGO" != 0 ]' 5 'mount -t tmpfs x /t'
    probar "un proceso que se separa también muere" 'true' 5 'setsid sleep 987654 & disown; exit 0'
    sleep 0.3
    if pgrep -f 'sleep 987654' > /dev/null; then echo "❌ quedó un proceso suelto"; malas=1; else echo "✅ ningún proceso suelto"; fi
    if [ -z "$(ls -d "${CG_ATAQUE:-/nada}"/c-* 2>/dev/null)" ]; then echo "✅ ningún cgroup suelto"; else echo "❌ quedaron cgroups"; malas=1; fi
    return $malas
}

mkdir -p "$CORRIDA"
case "$1" in
    correr) correr "$2" "$3" "$4" ;;
    cerrar) cerrar "$2" ;;
    reproducir) reproducir "$2" ;;
    hostil) hostil ;;
    *) morir "uso interno" ;;
esac
