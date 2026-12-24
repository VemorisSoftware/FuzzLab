#!/bin/sh
# Dentro de la caja: normal contra --release. Inside the box.
/cf/cforge prog.cfv > /t/n.out 2> /t/n.err; a=$?
[ "$a" -gt 128 ] && exit "$a"
/cf/cforge build prog.cfv --release -o /t/rel > /t/b.out 2>&1 || exit 0
/t/rel > /t/r.out 2> /t/r.err; b=$?
[ "$b" -gt 128 ] && { echo "señal solo en --release" >&2; exit "$b"; }
if [ "$a" -ne "$b" ] || ! cmp -s /t/n.out /t/r.out; then echo "DISTINTO codigo $a y $b"; diff /t/n.out /t/r.out | head -4; fi
exit 0
