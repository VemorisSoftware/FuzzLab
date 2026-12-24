# 🔬 Fuzz Lab on the VPS

*[Versión en español](README.md)*

> ⚠️ **Proprietary software.** See [LICENSE](../LICENSE).

It attacks C-Forge in **sessions**: one command starts it, it lasts as long as you say and turns itself off. Failures stay in private files on the VPS; nothing is published.

```sh
fuzzlab atacar 30m      # start (10m, 1h…; --cpu 70 changes the cap)
fuzzlab estado          # live: time left, cases per minute, failures, CPU, RAM and disk
fuzzlab parar           # stop and keep everything
fuzzlab reporte --en    # last session's report in English
```

Only one session runs at a time. If the VPS reboots during one, it does not start again by itself.

## Install

You need Ubuntu 24.04, x86-64, cgroups v2 (the default) and a user with sudo.

```sh
git clone https://github.com/VemorisSoftware/FuzzLab && cd FuzzLab
./vps/instalar.sh --ver --lector YOUR_USER     # shows every step, changes nothing
sudo ./vps/instalar.sh --lector YOUR_USER      # installs and tests the box
```

`--lector` names the user who can read failures without sudo. They must log out of SSH and back in once. `--disco-gb` sets the volume size (30 by default).

| What changes on the VPS | Where |
|---|---|
| Ubuntu packages | `bubblewrap` and `age` (plus `curl`, `git`, `openssl`, `e2fsprogs` if missing) |
| A user with no password, shell or sudo | `fuzzlab` |
| Its own volume, so it cannot fill the disk | `/var/lib/fuzzlab.img`, mounted at `/srv/fuzzlab` (one line in `/etc/fstab`) |
| Programs, owned by root | `/opt/fuzzlab` and the link `/usr/local/bin/fuzzlab` |
| The C-Forge under attack, read-only | `/opt/cforge-objetivo` |
| AppArmor permission, only for its own bubblewrap copy | `/etc/apparmor.d/fuzzlab-bwrap` |
| Two systemd timers: CPU credit (every minute) and backup (daily) | `/etc/systemd/system/fuzzlab-*` |

It opens no ports and stores no GitHub keys. To update: `git pull` and run the installer again. To remove it: `sudo ./vps/desinstalar.sh` (failures are kept).

## How each case is isolated

1. **User** `fuzzlab`, with no privileges.
2. **A systemd service** with caps on CPU, RAM (half the VPS, 16 GB at most) and processes; no network, and lower priority than your other services.
3. **A bubblewrap box** per case: no network, a read-only system, and in-memory `/t` and `/tmp` that vanish at the end.
4. **Limits per case:** 3 GB of memory, 1 core (4 with threads), 128 processes, 256 open files, 64 MB in each temporary folder, and time. A seccomp filter closes kernel calls no test needs.

`fuzzlab probar-caja` checks it by trying to get out of the box. A box shares the kernel with the VPS: it is not a virtual machine, so keep Ubuntu updated.

## CPU brake

Hostinger grants 0.60 × cores of credit per second and limits the VPS to 30 % if credit runs out ([rules](https://www.hostinger.com/support/how-cpu-credits-work-on-hostinger-vps/)). On a KVM 8 the maximum is 34,560 core-seconds. A 30-minute session at 85 % spends about 3,600: 10 %, counting the whole VPS at 85 %.

| Situation | What it does |
|---|---|
| Normal | Up to 85 % (`--cpu`, from 10 to 90) |
| Other services use CPU | Leaves them what they use plus 25 %, and always 5 % of the VPS free |
| Credit under 50 % | The whole VPS stays under 58 %: credit stops falling |
| Credit under 35 %, or signs that the VPS is already limited | 25 %, so credit recovers |

Credit is an **estimate** from `/proc/stat`; Hostinger does not show the real value. A fresh install starts at 50 %, to be safe: allow about 2 quiet hours before sessions use the full cap. `fuzzlab saldo` shows it.

## The target

Every `atacar` checks for a new version (`--sin-actualizar` skips it). It is installed only if **all three** checks pass: SHA-256, C-Forge's RSA-4096 signature, and Sigstore provenance, which must come from the official repo's `release.yml`. If one fails, the previous version stays and you are told.

`fuzzlab objetivo usar 6.29.0` switches versions.

## Engines

| Engine | What it looks for |
|---|---|
| **compilador** | Compiler crashes and compilations that never end. It uses a copy of the compiler with one marker per block: whatever reaches new code joins the corpus and is mutated again |
| **mutaciones** | Real programs with changes, when compiling and running |
| **propiedad** | Crashes and hangs in the borrow checker (`--propiedad`, `migrar --revisar`) |
| **stdlib** | JSON, Base64, URL, CSV, regex, XML, Markdown, compressors and PNG with hostile input |
| **cruzadas** | Wrong results: properties that must always hold |
| **programas** / **hilos** | Generated stress programs; several threads on the same data |
| **diferencial** | The same output in normal mode and with `--release` |
| **formato** / **bytes** | `cforge fmt`, and random bytes to the compiler |
| **memoria** | Leaks: peak at 1000 and at 4000 repetitions |
| **regresiones** | Tries known failures again: fixed, open or came back |

Time goes to the engines that find the most (new failures and coverage), with a minimum for all. Speed comparisons with other languages stay in GitHub Actions: on a busy VPS the numbers would not be honest.

## Reading a failure

`fuzzlab fallas` shows the index by severity and `fuzzlab ver FL-…` one card. They live in `/srv/fuzzlab/fallas/FL-…/`:

| File | Contents |
|---|---|
| `falla.md`, `falla.json` | Version, engine, seed, what happened, proposed severity, times seen |
| `caso.cfv` or `caso.bin` | The reduced program, or the exact input |
| `errores.txt`, `salida.txt` | What it printed |

- **Proposed severity** (you decide): *critical*, memory violations and structures corrupted by threads; *high*, crashes, hangs and wrong results; *medium*, leaks and programs that `fmt` breaks; *low*, the rest.
- **Family:** failures that crash the same way with the same message. They usually share a cause; from the tenth on, new ones are added to the first.
- **Reproduced 1 of 3** is not a false alarm: it may be a race between threads.

## Reproducing a failure

```sh
fuzzlab reproducir FL-0123456789     # three tries, inside the box, against the current target
```

Do not run a case outside the box: it is a random program.

## Encrypted backup (optional)

If you do not set it up, it does nothing. The VPS only holds the public key: it cannot open its own backups.

1. On your Mac: `brew install age`, then `age-keygen -o ~/fuzzlab-llave.txt`. Keep that file; no backup opens without it.
2. On the VPS, `/etc/fuzzlab/respaldo.pub` with the line that starts with `age1…`.
3. On Cloudflare R2: a private bucket and an API token that can write **only to that bucket**.
4. On the VPS, `/etc/fuzzlab/r2.conf` with `600` permissions (`sudo install -m 600 /dev/null /etc/fuzzlab/r2.conf` and `sudo nano /etc/fuzzlab/r2.conf`):

```
CUENTA=Cloudflare account identifier
BUCKET=bucket-name
LLAVE_ID=…
LLAVE_SECRETA=…
```

5. Run `fuzzlab respaldar` to test it. To open one on your Mac: `age -d -i ~/fuzzlab-llave.txt file.age | tar -xz`.

## What is missing

- **Phase 2:** ownership with deliberate violations, cryptography against OpenSSL, network parsers and the stress engine.
- **Phase 3:** servers, differential between versions, wasm and ARM64, and the AI engine. `--sin-ia` is already accepted, but no session uses AI today.
