#!/bin/bash
# vps/lib/seccomp.sh — escribe el filtro seccomp (BPF, x86-64) de la caja.
# Writes the box's seccomp filter: kernel calls no test program needs.
#   seccomp.sh > seccomp.bpf
set -eu
[ "$(uname -m)" = x86_64 ] || { echo "seccomp.sh: solo x86-64" >&2; exit 1; }
ins() { # codigo jt jf k → 8 bytes, little endian
    printf "\\x$(printf %02x $(( $1 & 255 )))\\x$(printf %02x $(( $1 >> 8 )))\\x$(printf %02x "$2")\\x$(printf %02x "$3")"
    printf "\\x$(printf %02x $(( $4 & 255 )))\\x$(printf %02x $(( $4 >> 8 & 255 )))\\x$(printf %02x $(( $4 >> 16 & 255 )))\\x$(printf %02x $(( $4 >> 24 & 255 )))"
}
PERMITIR=$(( 0x7fff0000 )); MATAR=$(( 0x80000000 )); EPERM=$(( 0x00050001 )); ENOSYS=$(( 0x00050026 ))
# ptrace mount umount2 pivot_root chroot swapon swapoff reboot sethostname
# setdomainname init_module delete_module finit_module kexec_load
# kexec_file_load bpf perf_event_open userfaultfd add_key request_key keyctl
# unshare setns io_uring_setup/enter/register open_tree move_mount fsopen
# fsconfig fsmount fspick mount_setattr process_vm_readv/writev pidfd_getfd
# acct quotactl iopl ioperm syslog settimeofday clock_settime clock_adjtime
# adjtimex name_to_handle_at open_by_handle_at kcmp vhangup
PROHIBIDAS="101 165 166 155 161 167 168 169 170 171 175 176 313 246 320 321 298 323 248 249 250 272 308 425 426 427 428 429 430 431 432 433 442 310 311 438 163 179 172 173 103 164 227 305 159 303 304 312 153"
LD=$(( 0x20 )); IGUAL=$(( 0x15 )); MAYOR=$(( 0x35 )); BITS=$(( 0x45 )); RET=$(( 0x06 ))
ins $LD 0 0 4                              # arquitectura
ins $IGUAL 1 0 $(( 0xc000003e ))
ins $RET 0 0 $MATAR
ins $LD 0 0 0                              # número de llamada
ins $MAYOR 0 1 $(( 0x40000000 ))           # x32
ins $RET 0 0 $MATAR
ins $IGUAL 0 1 435                         # clone3: que se use clone
ins $RET 0 0 $ENOSYS
for n in $PROHIBIDAS; do ins $IGUAL 0 1 "$n"; ins $RET 0 0 $EPERM; done
ins $IGUAL 0 3 56                          # clone: sin espacios de nombres nuevos
ins $LD 0 0 16
ins $BITS 0 1 $(( 0x7E020080 ))
ins $RET 0 0 $EPERM
ins $RET 0 0 $PERMITIR
