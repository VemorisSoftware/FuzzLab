# shellcheck shell=bash
# vps/lib/motores.sh — los motores. Cada motor_X corre una tanda corta (5 a 30 s)
# y suma a CASOS y PREMIO; el trabajador reparte el tiempo según el premio.
# The engines. Each motor_X runs a short batch and adds to CASOS and PREMIO.
MOTORES="regresiones compilador mutaciones propiedad stdlib cruzadas programas hilos diferencial formato bytes memoria"

azar() { echo $(( ((RANDOM << 15) | RANDOM) % $1 )); }
nueva_semilla() { SEMILLA=$(( (RANDOM << 30 | RANDOM << 15 | RANDOM) % 2147483000 + 1 )); }
seguir() { [ ! -e "$CORRIDA/fin" ]; }
elegir_archivo() { sed -n "$(( $(azar "$(wc -l < "$1")") + 1 ))p" "$1"; }
preparar_caso() { rm -rf "${W:?}/c"; mkdir -p "$W/c"; }
correr() { # MODO LIMITE — corre $W/c/prog.cfv
    CASOS=$(( CASOS + 1 )); repetir "$W/c/prog.cfv" "$1" "$2"
}
mutar() { # ORIGEN DESTINO VECES
    local i; cp "$1" "$W/m0"
    for (( i = 0; i < $3; i++ )); do awk -v semilla=$(( SEMILLA + i * 100003 )) -f "$LAB/mutar.awk" "$W/m0" > "$W/m1"; mv "$W/m1" "$W/m0"; done
    mv "$W/m0" "$2"
}
hay_falla() { [ -n "$CLAVE" ] && [ "$CLAVE" != limite ]; }
agotar() { : > "$CORRIDA/agotado/$1"; }

# ── Fallas conocidas: ¿siguen? ─────────────────────────────────────────────
motor_regresiones() {
    local d id clave modo lim archivo estado antes k=0
    for d in "$RAIZ"/fallas/FL-*/; do
        seguir || return
        [ -f "$d/datos.tsv" ] || continue
        id=$(basename "$d"); mkdir "$CORRIDA/reclamo/$id" 2>/dev/null || continue
        clave=$(sed -n 's/^clave\t//p' "$d/datos.tsv"); modo=$(sed -n 's/^modo\t//p' "$d/datos.tsv")
        lim=$(sed -n 's/^limite\t//p' "$d/datos.tsv"); archivo=$d/$(sed -n 's/^archivo\t//p' "$d/datos.tsv")
        case "$modo" in fuga:*|"") continue ;; esac
        estado=arreglada
        for _ in 1 2 3; do
            seguir || return
            CASOS=$(( CASOS + 1 )); repetir "$archivo" "$modo" "$lim"
            [ "$CLAVE" = "$clave" ] && { estado=abierta; break; }
        done
        [ -e "$CORRIDA/fin" ] && return
        {
            flock 8
            antes=$(sed -n 's/^estado\t//p' "$d/datos.tsv")
            if [ "$antes" = arreglada ] && [ "$estado" = abierta ]; then
                estado=volvió; PREMIO=$(( PREMIO + 20 ))
                printf '%s\t%s\t%s\t%s\n' "$id" "$(sed -n 's/^gravedad\t//p' "$d/datos.tsv")" regresiones "volvió a fallar|came back" >> "$CORRIDA/nuevas.tsv"
            fi
            [ "$antes" = volvió ] && [ "$estado" = abierta ] && estado=volvió
            sed -i "s/^estado\t.*/estado\t$estado/" "$d/datos.tsv"
            if [ "$estado" != arreglada ]; then sed -i "s/^ultima_version\t.*/ultima_version\t$VERSION/" "$d/datos.tsv"; fi
            timeout 20 "$INSTALACION/bin/registro" ficha "$d"
        } 8> "$RAIZ/estado/fallas.candado"
        printf '%s\t%s\n' "$id" "$estado" >> "$CORRIDA/regresiones.tsv"
        k=$(( k + 1 )); [ "$k" -ge 6 ] && return
    done
    agotar regresiones
}

# ── Compilador guiado por cobertura ────────────────────────────────────────
# El corpus empieza con los programas del repo de C-Forge. Cada caso que toca
# un bloque del compilador que nadie había tocado pasa al corpus.
motor_compilador() {
    local k base lista nuevos b
    lista=$W/corpus.lista
    for (( k = 0; k < 14; k++ )); do
        seguir || return
        nueva_semilla
        # Primero las semillas, una vez cada una; después, mutaciones.
        base=""
        if [ ! -e "$CORRIDA/agotado/semillas" ]; then
            while read -r b; do mkdir "$CORRIDA/reclamo/s-$(printf '%s' "$b" | md5sum | cut -c1-16)" 2>/dev/null && { base=$b; break; }; done < "$CORRIDA/semillas"
            [ -z "$base" ] && : > "$CORRIDA/agotado/semillas"
        fi
        preparar_caso
        if [ -n "$base" ]; then cp "$base" "$W/c/prog.cfv"
        else
            find "$RAIZ/corpus/compilador" -type f -name '*.cfv' > "$lista"
            [ -s "$lista" ] || cp "$CORRIDA/semillas" "$lista"
            base=$(elegir_archivo "$lista"); mutar "$base" "$W/c/prog.cfv" $(( RANDOM % 4 + 1 ))
            if [ $(( RANDOM % 4 )) -eq 0 ]; then    # cruce: un trozo de otro programa
                b=$(elegir_archivo "$lista"); { cat "$W/c/prog.cfv"; tail -n +$(( RANDOM % 40 + 1 )) "$b" | head -$(( RANDOM % 30 + 3 )); } > "$W/x"; mv "$W/x" "$W/c/prog.cfv"
            fi
        fi
        CASOS=$(( CASOS + 1 ))
        LIM=30; NUC=1; SACAR=cov.txt; AMBIENTE=(); caja "$W/c" /lab/cinst check prog.cfv
        ORIGEN=$base
        if hay_falla; then
            cp "$W/c/prog.cfv" "$W/sospecha"; b=$CLAVE
            # Tiene que fallar también en el compilador publicado, sin marcadores.
            repetir "$W/sospecha" check 20
            if hay_falla; then falla compilador "$CLAVE" "$W/sospecha" check 20 "$SEMILLA" "en el compilador · mutación de $(basename "$base")"; fi
            continue
        fi
        [ -s "$EXTRA" ] || continue
        {
            flock 7
            awk -v visto="$COBERTURA" 'BEGIN { while ((getline l < visto) > 0) v[l] } !($1 in v) { print $1 }' "$EXTRA" > "$W/nuevos"
            nuevos=$(wc -l < "$W/nuevos")
            if [ "$nuevos" -gt 0 ]; then
                cat "$W/nuevos" >> "$COBERTURA"
                cp "$W/c/prog.cfv" "$RAIZ/corpus/compilador/$(sha256sum "$W/c/prog.cfv" | cut -c1-20).cfv"
                PREMIO=$(( PREMIO + (nuevos > 10 ? 10 : nuevos) ))
            fi
        } 7> "$COBERTURA.candado"
    done
}

motor_mutaciones() {
    local k base
    for (( k = 0; k < 12; k++ )); do
        seguir || return
        nueva_semilla; base=$(elegir_archivo "$CORRIDA/semillas"); ORIGEN=$base
        preparar_caso; mutar "$base" "$W/c/prog.cfv" 2
        correr check 20
        if hay_falla; then falla compilador "$CLAVE" "$W/c/prog.cfv" check 20 "$SEMILLA" "en el compilador · mutación de $(basename "$base")"; continue; fi
        [ "$CODIGO" -ne 0 ] && continue
        correr run 20
        # Un programa mutado puede no terminar con razón: eso no es falla.
        case "$CLAVE" in ""|limite|lento|bloqueo) ;; *)
            falla mutaciones "$CLAVE" "$W/c/prog.cfv" run 20 "$SEMILLA" "al ejecutar · mutación de $(basename "$base")$(grep -aq 'función de C (extern)' "$ERR" && echo ' · dentro de una biblioteca externa')" ;;
        esac
    done
}

motor_propiedad() {
    local k base modo; [ -s "$CORRIDA/semillas-propiedad" ] || { agotar propiedad; return; }
    for (( k = 0; k < 12; k++ )); do
        seguir || return
        nueva_semilla
        if [ $(( k % 3 )) -eq 0 ]; then base=$(elegir_archivo "$CORRIDA/semillas"); else base=$(elegir_archivo "$CORRIDA/semillas-propiedad"); fi
        ORIGEN=$base; preparar_caso; mutar "$base" "$W/c/prog.cfv" 1
        case $(( RANDOM % 5 )) in 0) modo="prop:" ;; 1) modo="prop:--todos" ;; 2) modo="prop:--tolerante" ;; 3) modo="prop:--todos --tolerante" ;; 4) modo=migrar ;; esac
        correr "$modo" 30
        hay_falla && falla propiedad "$CLAVE" "$W/c/prog.cfv" "$modo" 30 "$SEMILLA" "en el revisor de préstamos ($modo) · mutación de $(basename "$base")"
    done
}

motor_stdlib() {
    local desde=0 ultimo caso objetivo
    nueva_semilla; ORIGEN=""; preparar_caso
    while seguir && [ "$desde" -lt 300 ]; do
        LIM=30; NUC=1; SACAR=-; AMBIENTE=(); caja "$W/c" /lab/ataques "$SEMILLA" 300 "$desde"
        if grep -q '^FIN' "$SAL"; then CASOS=$(( CASOS + 300 - desde )); return; fi
        [ "$CLAVE" = limite ] && return
        ultimo=$(grep -a '^caso ' "$SAL" | tail -1); caso=$(echo "$ultimo" | awk '{print $2}'); objetivo=$(echo "$ultimo" | awk '{print $3}')
        [ -n "$caso" ] || return
        CASOS=$(( CASOS + caso - desde + 1 ))
        # Sacar la entrada exacta de ese caso y repetirla sola.
        LIM=10; NUC=1; SACAR=entrada.bin; AMBIENTE=(); caja "$W/c" /lab/ataques "$SEMILLA" 300 0 "$caso" /t/entrada.bin
        cp "$EXTRA" "$W/entrada"
        repetir "$W/entrada" "stdlib:$objetivo" 30
        hay_falla && falla stdlib "$CLAVE" "$W/entrada" "stdlib:$objetivo" 30 "$SEMILLA" "$objetivo con una entrada de $(wc -c < "$W/entrada") bytes (caso $caso)" "$objetivo"
        desde=$(( caso + 1 ))
    done
}

motor_cruzadas() {
    local l prop; nueva_semilla; ORIGEN=""; preparar_caso; : > "$W/c/prog.cfv"
    CASOS=$(( CASOS + 100 )); repetir "$W/c/prog.cfv" "cruzadas:$SEMILLA" 120
    hay_falla || return
    l=$(grep -a -m1 '^FALLA ' "$SAL" || echo "FALLA $CLAVE"); prop=$(echo "$l" | sed 's/^FALLA \([^ |]*\).*/\1/')
    falla cruzadas "$CLAVE" "$W/c/prog.cfv" "cruzadas:$SEMILLA" 120 "$SEMILLA" "${l#FALLA }" "$prop"
}

motor_programas() {
    local k modo
    for (( k = 0; k < 4; k++ )); do
        seguir || return
        nueva_semilla; ORIGEN=""; preparar_caso
        timeout 10 "$INSTALACION/bin/generador" "$SEMILLA" > "$W/c/prog.cfv" || return
        modo=run; [ $(( SEMILLA % 4 )) -eq 0 ] && modo=estres
        correr "$modo" 60
        hay_falla && falla programas "$CLAVE" "$W/c/prog.cfv" "$modo" 60 "$SEMILLA" "programa de estrés ($modo)"
    done
}

motor_diferencial() {
    local k
    for (( k = 0; k < 4; k++ )); do
        seguir || return
        nueva_semilla; ORIGEN=""; preparar_caso
        timeout 10 "$INSTALACION/bin/generador" "$SEMILLA" > "$W/c/prog.cfv" || return
        correr diferencial 60
        # Dos ejecuciones seguidas: si no alcanzó el tiempo no dice nada.
        case "$CLAVE" in ""|limite|lento|bloqueo) ;; *) falla diferencial "$CLAVE" "$W/c/prog.cfv" diferencial 60 "$SEMILLA" "normal contra --release · $(grep -a -m1 '^DISTINTO' "$SAL")" ;; esac
    done
}

motor_hilos() {
    local k modo extra
    for (( k = 0; k < 3; k++ )); do
        seguir || return
        nueva_semilla; ORIGEN=""; preparar_caso; modo=hilos; extra=()
        [ $(( SEMILLA % 2 )) -eq 0 ] && { modo=hilos-estres; extra=(estres); }
        timeout 10 "$INSTALACION/bin/hilos" "$SEMILLA" "${extra[@]}" > "$W/c/prog.cfv" || return
        correr "$modo" 90
        hay_falla && falla hilos "$CLAVE" "$W/c/prog.cfv" "$modo" 90 "$SEMILLA" "varios hilos sobre los mismos datos ($modo) · $(grep -a -m1 '^FALLA hilos' "$SAL")"
    done
}

motor_formato() {
    local k base
    for (( k = 0; k < 8; k++ )); do
        seguir || return
        nueva_semilla; base=$(elegir_archivo "$CORRIDA/semillas"); ORIGEN=$base
        preparar_caso; mutar "$base" "$W/c/prog.cfv" 2
        correr formato 40
        hay_falla && falla formato "$CLAVE" "$W/c/prog.cfv" formato 40 "$SEMILLA" "cforge fmt · mutación de $(basename "$base")"
    done
}

motor_bytes() {
    local k
    for (( k = 0; k < 15; k++ )); do
        seguir || return
        ORIGEN=""; SEMILLA=0; preparar_caso
        head -c $(( RANDOM % 2000 + 1 )) /dev/urandom > "$W/c/prog.cfv"
        correr check 20
        hay_falla && falla bytes "$CLAVE" "$W/c/prog.cfv" check 20 "azar" "$(wc -c < "$W/c/prog.cfv") bytes al azar al compilador"
    done
}

# Fugas: pico de memoria con 1000 y con 4000 repeticiones.
motor_memoria() {
    local e a b
    for e in listas textos mapas closures excepciones json objetos enteros; do
        seguir || return
        mkdir "$CORRIDA/reclamo/m-$e" 2>/dev/null || continue
        ORIGEN=""; preparar_caso; : > "$W/c/prog.cfv"
        LIM=300; NUC=1; SACAR=-; AMBIENTE=(); caja "$W/c" /lab/fugas "$e" 1000; a=$MEM_MB
        [ -z "$CLAVE" ] && { LIM=900; NUC=1; SACAR=-; AMBIENTE=(); caja "$W/c" /lab/fugas "$e" 4000; b=$MEM_MB; }
        CASOS=$(( CASOS + 2 ))
        [ "$CLAVE" = limite ] && return
        [ -n "$CLAVE" ] && { registrar_memoria "$CLAVE" "$e" "código $CODIGO"; return; }
        printf '%s\t%s\t%s\n' "$e" "$a" "$b" >> "$CORRIDA/memoria.tsv"
        [ "$b" -gt $(( a * 2 )) ] && [ $(( b - a )) -gt 50 ] && registrar_memoria fuga "$e" "pico $a MB con 1000 repeticiones y $b MB con 4000"
        return
    done
    agotar memoria
}
registrar_memoria() { # sin reducir: el caso es un escenario de fugas.cfv
    printf '// /lab/fugas %s 1000 y 4000\n' "$2" > "$W/c/prog.cfv"
    { flock 6; printf 'memoria|%s|%s|\tFL-%s\n' "$1" "$2" "$(printf '%s' "memoria|$1|$2" | sha256sum | cut -c1-10)" >> "$CORRIDA/prefirmas"; } 6> "$CORRIDA/prefirmas.candado"
    ORIGEN=""; falla memoria "$1" "$W/c/prog.cfv" "fuga:$2" 900 0 "escenario $2: $3" "$2"
}
