# shellcheck shell=bash
# vps/lib/caja.sh — la caja: cada caso corre encerrado.
# The box: every single case runs isolated.
#
# Cuatro barreras: usuario sin privilegios, servicio limitado (systemd),
# bubblewrap (sin red, sistema de solo lectura, /t y /tmp en memoria) y
# límites por caso (cgroup v2, ulimit y filtro seccomp).
#
#   caja CARPETA_CASO CMD…
# Entrada (variables): LIM segundos · NUC núcleos · SACAR archivo de /t que se
#   entrega en $EXTRA · AMBIENTE (arreglo de VAR=valor)
# Salida: $SAL $ERR $EXTRA (archivos) · CODIGO MS CPU_MS MEM_MB · CLAVE
#   CLAVE: "" bien · bloqueo · lento · abort · fpe · memoria · segfault ·
#          bus · senalN · limite (la detuvo un límite de la caja: no es falla)
BWRAP=${FUZZLAB_BWRAP:-$INSTALACION/bin/bwrap}
SECCOMP=${FUZZLAB_SECCOMP:-$LIB/seccomp.bpf}
MEMORIA_KB=3000000      # memoria virtual: agotarla da «sin memoria» de C-Forge
MEMORIA_CG=3400M        # tope duro del cgroup, con lo escrito en /t y /tmp
PROCESOS=128
ARCHIVOS=256
DISCO=67108864          # 64 MB en /t y 64 MB en /tmp
SEQ=0

caja() {
    local caso=$1 t0 t1 cg="" sin_memoria=0 e; shift
    local lim=${LIM:-20} nuc=${NUC:-1} sacar=${SACAR:--}
    local entorno=()
    for e in "${AMBIENTE[@]}"; do entorno+=(--setenv "${e%%=*}" "${e#*=}"); done
    SEQ=$(( SEQ + 1 ))
    if [ -n "$CG_ATAQUE" ]; then
        cg=$CG_ATAQUE/c-${ID:-0}-$SEQ
        mkdir "$cg" || { CLAVE=limite; CODIGO=125; return 1; }
        echo "$MEMORIA_CG" > "$cg/memory.max"
        echo 0 > "$cg/memory.swap.max" 2>/dev/null
        echo 1 > "$cg/memory.oom.group"
        echo "$PROCESOS" > "$cg/pids.max"
        echo "$(( nuc * 100000 )) 100000" > "$cg/cpu.max"
    elif [ "${FUZZLAB_SIN_CGROUP:-}" != desarrollo ]; then
        morir "sin cgroups v2 no se ejecuta ningún caso"
    fi
    t0=${EPOCHREALTIME/./}
    (
        [ -n "$cg" ] && { echo 0 > "$cg/cgroup.procs" || exit 125; }
        ulimit -c 0 -n "$ARCHIVOS" -f 65536 -v "$MEMORIA_KB" || exit 125
        exec timeout -s KILL $(( lim + 5 )) "$BWRAP" \
            --unshare-all --die-with-parent --new-session --cap-drop ALL --clearenv \
            --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
            --ro-bind "$CF" /cf --ro-bind "$LAB" /lab --ro-bind "$caso" /caso \
            --proc /proc --dev /dev \
            --size "$DISCO" --tmpfs /t --size "$DISCO" --tmpfs /tmp \
            --remount-ro / --chdir /t \
            --setenv PATH /usr/bin --setenv HOME /t --setenv TMPDIR /tmp --setenv LC_ALL C.UTF-8 \
            --setenv CFORGE_STDLIB /cf/stdlib --setenv CFORGE_AVISOS_7 0 --setenv CFORGE_AVISOS_OBSOLETAS 0 \
            "${entorno[@]}" --seccomp 4 \
            /bin/sh /lab/interior.sh "$lim" "$sacar" "$@" 4< "$SECCOMP"
    ) < /dev/null > "$SAL" 2> "$ERR" 3> "$EXTRA"
    CODIGO=$?
    t1=${EPOCHREALTIME/./}
    MS=$(( (t1 - t0) / 1000 )); CPU_MS=0; MEM_MB=0
    if [ -n "$cg" ]; then
        CPU_MS=$(( $(sed -n 's/^usage_usec //p' "$cg/cpu.stat") / 1000 ))
        MEM_MB=$(( $(cat "$cg/memory.peak" 2>/dev/null || echo 0) / 1048576 ))
        sin_memoria=$(sed -n 's/^oom_kill //p' "$cg/memory.events")
        echo 1 > "$cg/cgroup.kill" 2>/dev/null
        for e in 1 2 3 4 5 6 7 8 9 10; do rmdir "$cg" 2>/dev/null && break; sleep 0.05; done
    fi
    CLAVE=""
    if [ -e "$CORRIDA/fin" ] && [ "$CODIGO" -eq 137 ]; then CLAVE=limite; return 0; fi
    if [ "$CODIGO" -eq 137 ] && [ "$MS" -ge $(( lim * 1000 )) ]; then
        if [ -n "$cg" ] && [ $(( CPU_MS * 100 / MS )) -lt 10 ]; then CLAVE=bloqueo; else CLAVE=lento; fi
        return 0
    fi
    [ "${sin_memoria:-0}" -gt 0 ] && { CLAVE=limite; return 0; }
    case "$CODIGO" in
        125) CLAVE=limite ;;
        134) CLAVE=abort ;;
        135) CLAVE=bus ;;
        136) CLAVE=fpe ;;
        137) CLAVE=memoria ;;
        139) CLAVE=segfault ;;
        153) CLAVE=limite ;;                       # SIGXFSZ: escribió demasiado
        *) [ "$CODIGO" -gt 128 ] && [ "$CODIGO" -lt 193 ] && CLAVE=senal$(( CODIGO - 128 )) ;;
    esac
    return 0
}
