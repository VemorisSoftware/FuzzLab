#!/bin/bash
# vps/pruebas/saldo.sh — el saldo y el freno, con cuentas hechas a mano para un
# KVM 8 (8 núcleos). Credit and brake checks, worked by hand for a KVM 8.
AQUI=$(cd "$(dirname "$0")/.." && pwd); export FUZZLAB_NUCLEOS=8 FUZZLAB_RAIZ=/nada
. "$AQUI/lib/comun.sh"; . "$AQUI/lib/saldo.sh"
malas=0
igual() { if [ "$2" = "$3" ]; then echo "✅ $1"; else echo "❌ $1: salió «$2», debía ser «$3»"; malas=1; fi; }
m=$(( SALDO_MAX / 100 ))
igual "saldo máximo: 34 560 núcleos·segundo" "$m" 34560
# 30 min al 85 %: gasta (6,8 − 4,8) × 1 800 = 3 600
igual "30 min al 85 % gastan 3 600 (10 %)" $(( (SALDO_MAX - $(saldo_siguiente "$SALDO_MAX" 180000 $(( 680 * 1800 )))) / 100 )) 3600
igual "30 min al 100 % gastan 5 760 (17 %)" $(( (SALDO_MAX - $(saldo_siguiente "$SALDO_MAX" 180000 $(( 800 * 1800 )))) / 100 )) 5760
igual "al 60 % ni gana ni gasta" "$(saldo_siguiente 1000000 6000 $(( 480 * 60 )))" 1000000
igual "no pasa del máximo" "$(saldo_siguiente "$SALDO_MAX" 6000 0)" "$SALDO_MAX"
igual "no baja de cero" "$(saldo_siguiente 100 6000 48000)" 0
prueba() { freno "$2" "$3" "$4" "$5"; igual "$1" "$META $FRENO" "$6"; }
prueba "saldo lleno, VPS tranquilo: 6,8 núcleos" 85 100 10 0 "680 no"
prueba "otros usan 2 núcleos: la sesión cede" 85 100 200 0 "510 otros-servicios"
prueba "saldo bajo 50 %: el VPS deja de gastar saldo" 85 49 30 0 "434 saldo-medio"
prueba "saldo bajo 35 %: 25 %, para recuperar" 85 34 30 0 "170 saldo-bajo"
prueba "VPS ya limitado (CPU robada): 25 %" 85 90 30 1 "170 vps-limitado"
prueba "otros ocupan casi todo: en pausa" 85 90 740 0 "0 pausa"
# Simulación: 6 horas pedidas al 90 % con 0,3 núcleos de otros servicios.
s=$SALDO_MAX; minimo=100
for (( i = 0; i < 10800; i++ )); do
    freno 90 $(( s * 100 / SALDO_MAX )) 30 0; s=$(saldo_siguiente "$s" 200 $(( (META + 30) * 2 )))
    p=$(( s * 100 / SALDO_MAX )); [ "$p" -lt "$minimo" ] && minimo=$p
done
if [ "$minimo" -ge 48 ]; then echo "✅ 6 h al 90 %: el saldo nunca baja del $minimo %"; else echo "❌ 6 h al 90 %: el saldo bajó al $minimo %"; malas=1; fi
for x in "30m 1800" "1h 3600" "90s 90" "45 2700" "08m 480"; do igual "duración ${x% *}" "$(segundos "${x% *}")" "${x#* }"; done
for x in "" "abc" "-5m" "m" "5m3"; do segundos "$x" > /dev/null && { echo "❌ aceptó la duración «$x»"; malas=1; }; done
exit $malas
