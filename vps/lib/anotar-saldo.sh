#!/bin/bash
# Anota el saldo de CPU estimado (cada minuto). Records the CPU credit estimate.
. "$(dirname "$(readlink -f "$0")")/comun.sh"; . "$LIB/saldo.sh"
saldo_anotar
