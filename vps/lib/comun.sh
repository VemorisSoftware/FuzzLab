# shellcheck shell=bash
# vps/lib/comun.sh — Fuzz Lab de Vemoris · rutas y funciones compartidas.
# Paths and shared helpers. Se incluye con "." desde bash; no se ejecuta solo.
RAIZ=${FUZZLAB_RAIZ:-/srv/fuzzlab}              # fallas, sesiones, corpus (volumen propio)
INSTALACION=${FUZZLAB_INSTALACION:-/opt/fuzzlab} # programas del laboratorio
OBJETIVOS=${FUZZLAB_OBJETIVOS:-/opt/cforge-objetivo} # versiones atacadas (solo lectura)
CORRIDA=${FUZZLAB_CORRIDA:-/run/fuzzlab}        # estado de la sesión en curso
USUARIO=fuzzlab
UNIDAD=fuzzlab-sesion
LIB=$INSTALACION/lib
umask 027
export LC_ALL=C.UTF-8

morir() { echo "fuzzlab: $*" >&2; exit 1; }
ahora() { date +%s; }
version_objetivo() { basename "$(readlink -f "$OBJETIVOS/actual" 2>/dev/null)" 2>/dev/null; }

# valor ARCHIVO CLAVE → el valor de «clave=valor»
valor() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }

# segundos 30m | 1h | 90s | 45 (minutos)
segundos() {
    case "$1" in
        *[!0-9smh]*|"") return 1 ;;
        *[0-9]h) echo $(( 10#${1%h} * 3600 )) ;;
        *[0-9]m) echo $(( 10#${1%m} * 60 )) ;;
        *[0-9]s) echo $(( 10#${1%s} )) ;;
        *[smh]*) return 1 ;;
        *) echo $(( 10#$1 * 60 )) ;;
    esac
}
