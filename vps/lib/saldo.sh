# shellcheck shell=bash
# vps/lib/saldo.sh — saldo de CPU estimado del VPS y freno de la sesión.
# Estimated CPU credit balance of the VPS, and the session's brake.
#
# Reglas de Hostinger (support/how-cpu-credits-work-on-hostinger-vps):
#   - se ganan 0,60 × núcleos por segundo y se gasta lo que usa TODO el VPS;
#   - el saldo máximo es 10 800 × (núcleos − 0,60 × núcleos) = 4 320 × núcleos;
#   - con saldo cero el VPS queda limitado al 30 %.
# Hostinger no muestra el saldo: aquí se calcula con /proc/stat. Un
# temporizador lo anota cada minuto y la sesión cada 2 segundos.
#
# Unidad interna: centésimas de núcleo·segundo (1 tic de /proc/stat).
NUCLEOS=${FUZZLAB_NUCLEOS:-$(nproc --all)}
SALDO_MAX=$(( 4320 * NUCLEOS * 100 ))
SALDO_ARCHIVO=${SALDO_ARCHIVO:-$RAIZ/estado/saldo}
PROC_STAT=${PROC_STAT:-/proc/stat}
PROC_UPTIME=${PROC_UPTIME:-/proc/uptime}

# saldo_leer_cpu → CPU_USO CPU_ROBO CPU_TOTAL (tics) y CPU_T (centésimas de s)
saldo_leer_cpu() {
    local _ u n s id io irq sirq robo _r up
    read -r _ u n s id io irq sirq robo _r < "$PROC_STAT"
    CPU_USO=$(( u + n + s + irq + sirq ))
    CPU_ROBO=$robo
    CPU_TOTAL=$(( CPU_USO + id + io + robo ))
    read -r up _r < "$PROC_UPTIME"
    CPU_T=$(( 10#${up/./} ))
}

# saldo_siguiente SALDO DT_CENTESIMAS USO_TICS → el saldo nuevo, entre 0 y el máximo
saldo_siguiente() {
    local s=$(( $1 + NUCLEOS * 60 * $2 / 100 - $3 ))
    [ "$s" -lt 0 ] && s=0
    [ "$s" -gt "$SALDO_MAX" ] && s=$SALDO_MAX
    echo "$s"
}

# saldo_anotar → actualiza el archivo; deja SALDO y SALDO_PCT.
# Sin historia parte en 50 %: la primera sesión empieza con el freno cerca.
saldo_anotar() {
    local arranque a_arr a_t a_uso a_saldo
    arranque=$(cat /proc/sys/kernel/random/boot_id)
    {
        flock 9
        saldo_leer_cpu
        a_arr=""; a_t=0; a_uso=0; a_saldo=$(( SALDO_MAX / 2 ))
        [ -s "$SALDO_ARCHIVO" ] && read -r a_arr a_t a_uso a_saldo < "$SALDO_ARCHIVO"
        if [ "$a_arr" = "$arranque" ] && [ "$CPU_T" -ge "$a_t" ] && [ "$CPU_USO" -ge "$a_uso" ]; then
            SALDO=$(saldo_siguiente "$a_saldo" $(( CPU_T - a_t )) $(( CPU_USO - a_uso )))
        else
            SALDO=$a_saldo          # arranque nuevo: el VPS apagado no gana ni gasta
        fi
        echo "$arranque $CPU_T $CPU_USO $SALDO" > "$SALDO_ARCHIVO.nuevo" && mv "$SALDO_ARCHIVO.nuevo" "$SALDO_ARCHIVO"
    } 9> "$SALDO_ARCHIVO.candado"
    SALDO_PCT=$(( SALDO * 100 / SALDO_MAX ))
}

# freno PCT_PEDIDO SALDO_PCT OTROS_CENTINUCLEOS ROBO_SOSTENIDO → META y FRENO
#   META: centésimas de núcleo que puede usar la sesión (0 = en pausa)
#   · los otros servicios van primero: se les deja lo que usan más un 25 %, y
#     siempre un 5 % del VPS libre;
#   · saldo bajo 50 %: el VPS entero no pasa del 58 % (deja de gastar saldo);
#   · saldo bajo 35 %, o CPU robada sostenida (señal de que el VPS ya está
#     limitado): 25 %, para que el saldo suba.
freno() {
    local pedido=$1 saldo=$2 otros=$3 robo=$4 tope
    META=$(( pedido * NUCLEOS )); FRENO=no
    tope=$(( 95 * NUCLEOS - otros * 5 / 4 ))
    [ "$META" -gt "$tope" ] && { META=$tope; FRENO=otros-servicios; }
    if [ "$saldo" -lt 50 ]; then
        tope=$(( 58 * NUCLEOS - otros ))
        [ "$META" -gt "$tope" ] && { META=$tope; FRENO=saldo-medio; }
    fi
    if [ "$saldo" -lt 35 ] || [ "$robo" = 1 ]; then
        tope=$(( 25 * NUCLEOS - otros ))
        if [ "$META" -gt "$tope" ]; then
            META=$tope
            if [ "$robo" = 1 ]; then FRENO=vps-limitado; else FRENO=saldo-bajo; fi
        fi
    fi
    [ "$META" -lt 25 ] && { META=0; FRENO=pausa; }
    return 0
}
