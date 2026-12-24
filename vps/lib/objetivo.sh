#!/bin/bash
# vps/lib/objetivo.sh — baja, verifica e instala la versión de C-Forge atacada.
# Downloads, verifies and installs the C-Forge version under attack.
#   objetivo.sh instalar X.Y.Z | actualizar | usar X.Y.Z | ver
#
# Una versión solo se instala si pasa TODO esto (si algo falla, sigue la que
# estaba): SHA-256 · firma RSA-4096 de SHA256SUMS · firma de procedencia
# (Sigstore, gh attestation verify) hecha por release.yml del repo oficial ·
# y el código fuente es exactamente el commit que nombra esa procedencia.
# No usa ningún token: todo lo que lee es público.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/comun.sh"
umask 022
REPO=VemorisSoftware/cforge
GITHUB=https://github.com/$REPO
API=https://api.github.com/repos/$REPO
GH=$INSTALACION/bin/gh
ENTRANTE=""; trap '[ -z "$ENTRANTE" ] || rm -rf -- "$ENTRANTE"' EXIT
bajar() { timeout 180 curl -fsSL --proto '=https' --max-filesize 209715200 -o "$2" "$1"; }

ultima() {
    timeout 30 curl -fsSL --proto '=https' "$API/releases/latest" \
        | sed -n 's/^ *"tag_name": *"v\([0-9.]*\)".*/\1/p' | head -1
}

instalar() {
    local v=$1 t paquete suma commit
    [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || morir "versión no válida: $v"
    if [ -f "$OBJETIVOS/$v/VERIFICADO" ]; then echo "La $v ya está instalada y verificada."; return 0; fi
    install -d -m 755 "$OBJETIVOS"
    t=$(mktemp -d "$OBJETIVOS/.entrante-XXXXXX"); ENTRANTE=$t
    paquete=cforge-$v-linux-x64
    bajar "$GITHUB/releases/download/v$v/SHA256SUMS" "$t/SHA256SUMS" || morir "no se pudo bajar SHA256SUMS de la $v"
    bajar "$GITHUB/releases/download/v$v/SHA256SUMS.sig" "$t/SHA256SUMS.sig" || morir "la $v no trae firma: no se instala"
    bajar "$GITHUB/releases/download/v$v/$paquete.tar.gz" "$t/$paquete.tar.gz" || morir "no se pudo bajar $paquete"
    timeout 20 openssl dgst -sha256 -verify "$LIB/llave-cforge.pem" -signature "$t/SHA256SUMS.sig" "$t/SHA256SUMS" > /dev/null \
        || morir "🚨 la firma RSA de la $v NO corresponde: no se instala"
    grep -q "^[0-9a-f]\{64\}  $paquete.tar.gz\$" "$t/SHA256SUMS" || morir "SHA256SUMS no incluye $paquete.tar.gz"
    (cd "$t" && grep "  $paquete.tar.gz\$" SHA256SUMS | sha256sum --check --quiet --strict) || morir "🚨 la suma SHA-256 de la $v no coincide: no se instala"
    suma=$(sha256sum "$t/$paquete.tar.gz" | cut -d' ' -f1)
    # Sigstore: se bajan las atestaciones públicas y se verifican sin cuenta.
    timeout 30 curl -fsSL --proto '=https' "$API/attestations/sha256:$suma" -o "$t/atestaciones.json" || morir "no se pudieron bajar las atestaciones de la $v"
    "$INSTALACION/bin/registro" atestaciones "$t/atestaciones.json" "$t/atestaciones.jsonl" || morir "atestaciones ilegibles"
    env -i HOME="$t" PATH=/usr/bin GH_NO_UPDATE_NOTIFIER=1 timeout 90 "$GH" attestation verify "$t/$paquete.tar.gz" \
        --bundle "$t/atestaciones.jsonl" --repo "$REPO" \
        --signer-workflow "$REPO/.github/workflows/release.yml" --deny-self-hosted-runners \
        --predicate-type https://slsa.dev/provenance/v1 --format json > "$t/procedencia.json" 2> "$t/gh.err" \
        || { sed -n 1,5p "$t/gh.err" >&2; morir "🚨 Sigstore no verificó la $v: no se instala"; }
    commit=$("$INSTALACION/bin/registro" commit "$t/procedencia.json") || morir "la procedencia no dice el commit"
    [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || morir "commit de procedencia no válido"
    # El código fuente (para la cobertura y las semillas): git comprueba que lo
    # bajado es ese commit, porque se pide por su identificador.
    git init -q "$t/fuente"
    timeout 180 git -C "$t/fuente" fetch -q --depth 1 "$GITHUB" "$commit" || morir "no se pudo bajar el código fuente"
    git -C "$t/fuente" checkout -q --detach "$commit"
    [ "$(git -C "$t/fuente" rev-parse HEAD)" = "$commit" ] || morir "el código fuente no es el commit de la procedencia"
    rm -rf "$t/fuente/.git"
    mkdir "$t/nueva"
    tar -xzf "$t/$paquete.tar.gz" -C "$t/nueva" --strip-components=1 --no-same-owner --no-same-permissions
    mv "$t/fuente" "$t/nueva/fuente"
    printf 'version=%s\nsha256=%s\ncommit=%s\nfecha=%s\nfirmas=SHA-256, RSA-4096, Sigstore\n' "$v" "$suma" "$commit" "$(date -u +%FT%TZ)" > "$t/nueva/VERIFICADO"
    chown -R root:root "$t/nueva"; chmod -R a+rX,go-w "$t/nueva"
    mv "$t/nueva" "$OBJETIVOS/$v"
    echo "✅ C-Forge $v verificada (SHA-256, RSA-4096 y Sigstore; commit ${commit:0:12}) e instalada."
}

usar() {
    local v=$1 antes
    [ -f "$OBJETIVOS/$v/VERIFICADO" ] || instalar "$v"
    antes=$(version_objetivo)
    if [ -n "$antes" ] && [ "$antes" != "$v" ]; then ln -sfn "$OBJETIVOS/$antes" "$OBJETIVOS/anterior"; fi
    ln -sfn "$OBJETIVOS/$v" "$OBJETIVOS/actual"
    echo "Objetivo: C-Forge $v"
}

case "${1:-ver}" in
    instalar) [ $# -eq 2 ] || morir "falta la versión"; instalar "$2" ;;
    usar) [ $# -eq 2 ] || morir "falta la versión"; usar "$2" ;;
    actualizar)
        v=$(ultima) || v=""
        [ -n "$v" ] || morir "no se pudo consultar GitHub Releases"
        if [ "$v" = "$(version_objetivo)" ]; then echo "Objetivo al día: C-Forge $v"; else usar "$v"; fi ;;
    ver)
        for n in actual anterior; do
            [ -e "$OBJETIVOS/$n" ] || { echo "$n: ninguna"; continue; }
            echo "$n: $(tr '\n' ' ' < "$OBJETIVOS/$n/VERIFICADO")"
        done ;;
    *) morir "uso: objetivo.sh instalar|usar X.Y.Z · actualizar · ver" ;;
esac
