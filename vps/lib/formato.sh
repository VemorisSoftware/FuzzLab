#!/bin/sh
# Dentro de la caja: cforge fmt no rompe un programa y es estable. Inside the box.
/cf/cforge check prog.cfv > /t/o 2>&1; r=$?
[ "$r" -gt 128 ] && exit "$r"
[ "$r" -ne 0 ] && exit 0
cp prog.cfv f1.cfv; /cf/cforge fmt f1.cfv > /t/o 2>&1; r=$?
[ "$r" -gt 128 ] && exit "$r"
[ "$r" -ne 0 ] && exit 0
if ! /cf/cforge check f1.cfv > /t/o 2>&1; then echo "FORMATO rompe"; exit 0; fi
cp f1.cfv f2.cfv; /cf/cforge fmt f2.cfv > /t/o 2>&1
cmp -s f1.cfv f2.cfv || echo "FORMATO no-idempotente"
exit 0
