# shellcheck shell=bash
# vps/lib/fallas.sh — confirma, reduce, agrupa y guarda cada falla.
# Confirms, minimizes, groups and stores every failure.
# Las fallas son privadas: solo archivos en $RAIZ/fallas (usuario fuzzlab y Javier).

# repetir ARCHIVO MODO LIMITE → corre el caso en la caja; deja CLAVE.
# MODO: run · estres · release · check · fmt · prop:BANDERAS · migrar ·
#       hilos · cobertura-hilos · stdlib:OBJETIVO · cruzadas:SEMILLA · regresado
repetir() {
    local archivo=$1 modo=$2 nombre=prog.cfv
    case "$modo" in stdlib:*) nombre=entrada.bin ;; esac
    rm -rf "${W:?}/r"; mkdir -p "$W/r"; cp "$archivo" "$W/r/$nombre"
    orden_de "$modo"
    LIM=$3; NUC=$ORDEN_NUC; SACAR=-; AMBIENTE=("${ORDEN_AMB[@]}"); caja "$W/r" "${ORDEN[@]}"
    # Un proceso que termina «bien» también puede ser falla en estos modos.
    if [ -z "$CLAVE" ]; then
        case "$modo" in
            stdlib:*) grep -q '^FIN' "$SAL" || CLAVE=escape ;;
            cruzadas:*) grep -q '^FALLA ' "$SAL" && CLAVE=incorrecto ;;
            hilos|hilos-estres) grep -q '^FALLA hilos' "$SAL" && CLAVE=estructura ;;
            diferencial) grep -q '^DISTINTO' "$SAL" && CLAVE=distinto ;;
            formato) sed -n 's/^FORMATO //p' "$SAL" | head -1 | grep -q . && CLAVE=$(sed -n 's/^FORMATO //p' "$SAL" | head -1) ;;
        esac
    fi
}

# orden_de MODO → ORDEN (dentro de la caja), ORDEN_AMB y ORDEN_NUC
orden_de() {
    ORDEN_AMB=(); ORDEN_NUC=1
    case "$1" in
        run) ORDEN=(/cf/cforge prog.cfv) ;;
        estres) ORDEN=(/cf/cforge prog.cfv); ORDEN_AMB=(CFORGE_GC_ESTRES=1) ;;
        check) ORDEN=(/cf/cforge check prog.cfv) ;;
        prop:*) read -ra ORDEN <<< "/cf/cforge check --propiedad ${1#prop:} prog.cfv" ;;
        migrar) ORDEN=(/cf/cforge migrar --revisar prog.cfv) ;;
        hilos) ORDEN=(/cf/cforge prog.cfv); ORDEN_NUC=4 ;;
        hilos-estres) ORDEN=(/cf/cforge prog.cfv); ORDEN_NUC=4; ORDEN_AMB=(CFORGE_GC_ESTRES=1) ;;
        diferencial) ORDEN=(/bin/sh /lab/diferencial.sh) ;;
        formato) ORDEN=(/bin/sh /lab/formato.sh) ;;
        stdlib:*) ORDEN=(/lab/ataques --archivo "${1#stdlib:}" entrada.bin) ;;
        cruzadas:*) ORDEN=(/lab/cruzadas "${1#cruzadas:}" 100) ;;
        *) morir "modo desconocido: $1" ;;
    esac
}

nombre_clave() { # CLAVE → ES|EN
    case "$1" in
        bloqueo) echo "no termina: bloqueado sin usar CPU|hangs: blocked without using CPU" ;;
        lento) echo "no termina a tiempo|does not finish in time" ;;
        abort) echo "abort (SIGABRT)|abort (SIGABRT)" ;;
        bus) echo "error de bus (SIGBUS)|bus error (SIGBUS)" ;;
        fpe) echo "error aritmético (SIGFPE)|arithmetic error (SIGFPE)" ;;
        memoria) echo "matado (SIGKILL)|killed (SIGKILL)" ;;
        segfault) echo "violación de memoria (SIGSEGV)|memory violation (SIGSEGV)" ;;
        senal*) echo "señal ${1#senal}|signal ${1#senal}" ;;
        escape) echo "error que intentar/capturar no atrapó|error that try/catch did not catch" ;;
        incorrecto) echo "resultado incorrecto|wrong result" ;;
        estructura) echo "estructura rota con varios hilos|structure corrupted by threads" ;;
        distinto) echo "resultado distinto en --release|different result with --release" ;;
        rompe) echo "cforge fmt rompe un programa válido|cforge fmt breaks a valid program" ;;
        no-idempotente) echo "cforge fmt da otro resultado la segunda vez|cforge fmt is not idempotent" ;;
        fuga) echo "posible fuga de memoria|possible memory leak" ;;
        *) echo "$1|$1" ;;
    esac
}

# Propuesta de gravedad; la decide Javier.
gravedad_de() { # MOTOR CLAVE
    case "$2" in
        segfault|bus|estructura) echo critica ;;
        incorrecto|distinto|abort|fpe|memoria|senal*|bloqueo|lento|escape) echo alta ;;
        fuga|rompe) echo media ;;
        *) echo baja ;;
    esac
}

huella() { grep -av '^ *//' "$1" | sed 's/[0-9][0-9]*/N/g' | tr -s ' \t' ' ' | sha256sum | cut -c1-16; }
una_linea() { tr '\n\t\r' '   ' | tr -d '\000-\010\013\014\016-\037' | iconv -c -f UTF-8 -t UTF-8 | cut -c1-300; }

# minimizar ARCHIVO MODO CLAVE LIMITE → ARCHIVO queda reducido (máx. 90 s)
minimizar() {
    local f=$1 modo=$2 clave=$3 lim=$4 tope n paso i j quito
    tope=$(( $(ahora) + 90 )); cp "$f" "$W/actual"
    n=$(wc -l < "$W/actual"); paso=$(( (n + 1) / 2 ))
    while [ "$paso" -ge 1 ] && [ "$(ahora)" -lt "$tope" ] && [ ! -e "$CORRIDA/fin" ]; do
        i=1; quito=0
        while [ "$i" -le "$n" ] && [ "$(ahora)" -lt "$tope" ] && [ ! -e "$CORRIDA/fin" ]; do
            j=$(( i + paso - 1 ))
            sed "${i},${j}d" "$W/actual" > "$W/candidato"
            CLAVE=""
            [ -s "$W/candidato" ] && repetir "$W/candidato" "$modo" "$lim"
            if [ "$CLAVE" = "$clave" ]; then
                mv "$W/candidato" "$W/actual"; n=$(wc -l < "$W/actual"); quito=1
            else i=$(( i + paso )); fi
        done
        [ "$quito" -eq 0 ] && paso=$(( paso / 2 ))
        [ "$paso" -gt "$n" ] && paso=$n
    done
    cp "$W/actual" "$f"
}

# falla MOTOR CLAVE ARCHIVO MODO LIMITE SEMILLA DETALLE [FIRMA]
# Suma PREMIO si es nueva. Los valores de la caja (CODIGO, MS…) son del caso
# que se acaba de correr.
falla() {
    local motor=$1 clave=$2 archivo=$3 modo=$4 lim=$5 semilla=$6 detalle=$7 firma=${8:-}
    local codigo=$CODIGO ms=$MS cpu=$CPU_MS mem=$MEM_MB pre id="" d ext=.cfv repite=1 total=1 antes despues i nombre g familia
    [ -e "$CORRIDA/fin" ] && [ "$clave" = limite ] && return
    case "$modo" in stdlib:*) ext=.bin ;; cruzadas:*) ext=.txt ;; esac
    cp "$archivo" "$W/falla$ext"; archivo=$W/falla$ext
    head -c 4000 "$ERR" > "$W/falla.err"; head -c 4000 "$SAL" > "$W/falla.sal"
    # Familia: misma forma de caer y mismo mensaje de C-Forge.
    familia=$(printf '%s' "$clave|$(grep -a -m1 'C-Forge\]' "$W/falla.err" | sed 's/[^ ]*\.cfv[:0-9]*//; s/[0-9][0-9]*/N/g')" | sha256sum | cut -c1-6)
    # Prefirma: evita reducir de nuevo algo que ya se redujo en esta sesión.
    pre="$motor|$clave|${firma:-$( { grep -a -m1 'C-Forge\]' "$W/falla.err" || head -1 "$W/falla.err"; } | sed 's/[0-9][0-9]*/N/g' | head -c 120 | una_linea)}|$(basename "${ORIGEN:-}")"
    id=$(awk -F '\t' -v p="$pre" '$1 == p {print $2; exit}' "$CORRIDA/prefirmas" 2>/dev/null)
    if [ -z "$id" ]; then
        for i in 1 2; do
            [ -e "$CORRIDA/fin" ] && break
            total=$(( total + 1 )); repetir "$archivo" "$modo" "$lim"; [ "$CLAVE" = "$clave" ] && repite=$(( repite + 1 ))
        done
        if [ "$ext" = .cfv ] && [ "$repite" -gt 1 ]; then
            antes=$(wc -l < "$archivo"); minimizar "$archivo" "$modo" "$clave" "$lim"; despues=$(wc -l < "$archivo")
            [ "$despues" -lt "$antes" ] && detalle="$detalle · reducido de $antes a $despues líneas"
        fi
        [ -z "$firma" ] && firma=$(huella "$archivo")
        id=FL-$(printf '%s' "$motor|$clave|$firma" | sha256sum | cut -c1-10)
        # Diez fallas distintas de la misma familia bastan: las demás se suman a la primera.
        if [ ! -d "$RAIZ/fallas/$id" ]; then
            i=$(grep -l "^familia	$familia\$" "$RAIZ"/fallas/FL-*/datos.tsv 2>/dev/null)
            [ -n "$i" ] && [ "$(echo "$i" | wc -l)" -ge 10 ] && id=$(basename "$(dirname "$(echo "$i" | head -1)")")
        fi
        printf '%s\t%s\n' "$pre" "$id" >> "$CORRIDA/prefirmas"
    fi
    d=$RAIZ/fallas/$id; nombre=$(nombre_clave "$clave"); g=$(gravedad_de "$motor" "$clave")
    {
        flock 8
        if [ -d "$d" ]; then
            sed -i "s/^veces\t.*/veces\t$(( $(sed -n 's/^veces\t//p' "$d/datos.tsv") + 1 ))/; s/^ultima\t.*/ultima\t$(date -u +%FT%TZ)/; s/^ultima_version\t.*/ultima_version\t$VERSION/" "$d/datos.tsv"
            if grep -q '^estado	arreglada' "$d/datos.tsv"; then
                sed -i 's/^estado\t.*/estado\tvolvió/' "$d/datos.tsv"
                printf '%s\t%s\t%s\t%s\n' "$id" "$g" "$motor" "volvió · came back: $nombre" >> "$CORRIDA/nuevas.tsv"
            fi
        else
            mkdir "$d"; cp "$archivo" "$d/caso$ext"; cp "$W/falla.err" "$d/errores.txt"; cp "$W/falla.sal" "$d/salida.txt"
            printf '%s\t%s\n' id "$id" fecha "$(date -u +%FT%TZ)" ultima "$(date -u +%FT%TZ)" version "$VERSION" ultima_version "$VERSION" \
                motor "$motor" semilla "$semilla" plataforma "linux-x64 · $(uname -r)" que_es "${nombre%%|*}" que_en "${nombre##*|}" \
                clave "$clave" familia "$familia" codigo "$codigo" ms "$ms" cpu_ms "$cpu" memoria_mb "$mem" gravedad "$g" repite "$repite de $total" \
                detalle "$(printf '%s' "$detalle" | una_linea)" modo "$modo" limite "$lim" archivo "caso$ext" sesion "$SESION" veces 1 estado abierta > "$d/datos.tsv"
            printf '%s\t%s\t%s\t%s\n' "$id" "$g" "$motor" "$nombre" >> "$CORRIDA/nuevas.tsv"
            PREMIO=$(( PREMIO + 20 ))
        fi
        timeout 20 "$INSTALACION/bin/registro" ficha "$d" || echo "aviso: no se pudo escribir la ficha de $id" >&2
        printf '%s\n' "$id" >> "$CORRIDA/vistas"
    } 8> "$RAIZ/estado/fallas.candado"
}
