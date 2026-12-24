#!/bin/sh
# vps/lib/interior.sh — lo primero que corre DENTRO de la caja.
# First thing that runs INSIDE the box: copies the case, runs it with its time
# limit and hands back (fd 3) the one file asked for.
#   interior.sh LIMITE_S SACAR CMD…      SACAR: archivo que se entrega, o "-"
lim=$1; sacar=$2; shift 2
cp -r /caso/. /t/ 2>/dev/null
cd /t || exit 125
timeout -s KILL "$lim" "$@" 3>&-
r=$?
[ "$sacar" != - ] && [ -f "/t/$sacar" ] && cat "/t/$sacar" >&3
exit "$r"
