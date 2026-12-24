# 🔬 Fuzz Lab en el VPS

*[English version](README.en.md)*

> ⚠️ **Software propietario.** Ver [LICENSE](../LICENSE).

Ataca C-Forge por **sesiones**: se prende con un comando, dura lo que le digas y se apaga solo. Las fallas quedan en archivos privados del VPS; no se publica nada.

```sh
fuzzlab atacar 30m      # empieza (10m, 1h…; --cpu 70 cambia el tope)
fuzzlab estado          # en vivo: tiempo restante, casos por minuto, fallas, CPU, RAM y disco
fuzzlab parar           # la corta y guarda todo
fuzzlab reporte         # el reporte de la última sesión (--en: en inglés)
```

Solo hay una sesión a la vez. Si el VPS se reinicia en medio de una, no vuelve a empezar sola.

## Instalar

Requisitos: Ubuntu 24.04, x86-64, cgroups v2 (viene así) y un usuario con sudo.

```sh
git clone https://github.com/VemorisSoftware/FuzzLab && cd FuzzLab
./vps/instalar.sh --ver --lector TU_USUARIO     # muestra cada paso, sin cambiar nada
sudo ./vps/instalar.sh --lector TU_USUARIO      # instala y prueba la caja
```

`--lector` es el usuario que podrá leer las fallas sin sudo. Tiene que cerrar y abrir su sesión SSH una vez. `--disco-gb` cambia el tamaño del volumen (30 por defecto).

| Qué cambia en el VPS | Dónde |
|---|---|
| Paquetes de Ubuntu | `bubblewrap` y `age` (y `curl`, `git`, `openssl`, `e2fsprogs` si faltan) |
| Usuario sin contraseña, consola ni sudo | `fuzzlab` |
| Volumen propio, para no llenar el disco | `/var/lib/fuzzlab.img`, montado en `/srv/fuzzlab` (una línea en `/etc/fstab`) |
| Programas, de root | `/opt/fuzzlab` y el enlace `/usr/local/bin/fuzzlab` |
| C-Forge atacado, de solo lectura | `/opt/cforge-objetivo` |
| Permiso de AppArmor, solo para su copia de bubblewrap | `/etc/apparmor.d/fuzzlab-bwrap` |
| Dos tareas de systemd: saldo de CPU (cada minuto) y respaldo (diario) | `/etc/systemd/system/fuzzlab-*` |

No abre puertos ni guarda llaves de GitHub. Para actualizar: `git pull` y volver a correr el instalador. Para quitarlo: `sudo ./vps/desinstalar.sh` (conserva las fallas).

## Cómo se aísla cada caso

1. **Usuario** `fuzzlab`, sin privilegios.
2. **Servicio de systemd** con topes de CPU, RAM (la mitad del VPS, máximo 16 GB) y procesos; sin red y con menos prioridad que los demás servicios.
3. **Caja de bubblewrap** por caso: sin red, el sistema en solo lectura, y `/t` y `/tmp` en memoria, que desaparecen al terminar.
4. **Límites por caso:** 3 GB de memoria, 1 núcleo (4 con hilos), 128 procesos, 256 archivos abiertos, 64 MB en cada carpeta temporal, y tiempo. Un filtro seccomp cierra las llamadas al kernel que ninguna prueba necesita.

`fuzzlab probar-caja` lo comprueba con intentos de salir de la caja. Una caja comparte el kernel con el VPS: no equivale a una máquina virtual, así que mantén Ubuntu actualizado.

## Freno de CPU

Hostinger da 0,60 × núcleos por segundo de saldo, y limita el VPS al 30 % si el saldo se agota ([reglas](https://www.hostinger.com/support/how-cpu-credits-work-on-hostinger-vps/)). En un KVM 8 el máximo es de 34 560 núcleos·segundo. Una sesión de 30 minutos al 85 % gasta unos 3 600: el 10 %, contando el VPS entero al 85 %.

| Situación | Qué hace |
|---|---|
| Normal | Hasta 85 % (`--cpu`, de 10 a 90) |
| Otros servicios usan CPU | Les deja lo que usan más un 25 %, y siempre un 5 % del VPS libre |
| Saldo bajo 50 % | El VPS entero no pasa del 58 %: el saldo deja de bajar |
| Saldo bajo 35 %, o señales de que el VPS ya está limitado | 25 %, para que el saldo suba |

El saldo es una **estimación** hecha con `/proc/stat`; Hostinger no muestra el valor real. Recién instalado parte en 50 %, por precaución: espera unas 2 horas con el VPS tranquilo para que las sesiones usen todo el tope. `fuzzlab saldo` lo muestra.

## El objetivo

Cada `atacar` revisa si hay una versión nueva (`--sin-actualizar` lo evita). Se instala solo si pasan **las tres** verificaciones: SHA-256, la firma RSA-4096 de C-Forge y la procedencia de Sigstore, que debe venir de `release.yml` del repo oficial. Si una falla, sigue la versión anterior y se avisa.

`fuzzlab objetivo usar 6.29.0` cambia de versión.

## Motores

| Motor | Qué busca |
|---|---|
| **compilador** | Caídas y compilaciones que no terminan. Usa una copia del compilador con un marcador por bloque: lo que toca código nuevo pasa al corpus y se vuelve a mutar |
| **mutaciones** | Programas reales con cambios, al compilar y al ejecutar |
| **propiedad** | Caídas y cuelgues del revisor de préstamos (`--propiedad`, `migrar --revisar`) |
| **stdlib** | JSON, Base64, URL, CSV, regex, XML, Markdown, compresores y PNG con entradas hostiles |
| **cruzadas** | Resultados incorrectos: propiedades que siempre deben cumplirse |
| **programas** / **hilos** | Programas de estrés generados; varios hilos sobre los mismos datos |
| **diferencial** | Lo mismo en modo normal y con `--release` |
| **formato** / **bytes** | `cforge fmt` y bytes al azar al compilador |
| **memoria** | Fugas: pico con 1000 y con 4000 repeticiones |
| **regresiones** | Vuelve a probar las fallas conocidas: arreglada, abierta o volvió |

El tiempo se reparte según lo que cada motor encuentra (fallas y cobertura nuevas), con un mínimo para todos. La comparación de velocidad con otros lenguajes sigue en GitHub Actions: con el VPS ocupado no daría números honestos.

## Leer una falla

`fuzzlab fallas` muestra el índice por gravedad y `fuzzlab ver FL-…` una ficha. Están en `/srv/fuzzlab/fallas/FL-…/`:

| Archivo | Contenido |
|---|---|
| `falla.md`, `falla.json` | Versión, motor, semilla, qué pasó, gravedad propuesta, cuántas veces apareció |
| `caso.cfv` o `caso.bin` | El programa reducido, o la entrada exacta |
| `errores.txt`, `salida.txt` | Lo que escribió |

- **Gravedad propuesta** (la decides tú): *crítica*, violaciones de memoria y estructuras rotas con hilos; *alta*, caídas, cuelgues y resultados incorrectos; *media*, fugas y programas que `fmt` rompe; *baja*, el resto.
- **Familia:** fallas que caen igual y con el mismo mensaje. Suelen tener la misma causa; desde la décima, las nuevas se suman a la primera.
- **Se repite 1 de 3** no es una falsa alarma: puede ser una carrera entre hilos.

## Reproducir una falla

```sh
fuzzlab reproducir FL-0123456789     # tres intentos, dentro de la caja, contra el objetivo actual
```

No corras un caso fuera de la caja: es un programa al azar.

## Respaldo cifrado (opcional)

Sin configurar, no hace nada. El VPS solo tiene la llave pública: no puede abrir sus propios respaldos.

1. En tu Mac: `brew install age`, después `age-keygen -o ~/fuzzlab-llave.txt`. Guarda ese archivo; sin él no se abre ningún respaldo.
2. En el VPS, `/etc/fuzzlab/respaldo.pub` con la línea que empieza con `age1…`.
3. En Cloudflare R2: un bucket privado y un token de API con permiso de escritura **solo sobre ese bucket**.
4. En el VPS, `/etc/fuzzlab/r2.conf` con permisos `600` (`sudo install -m 600 /dev/null /etc/fuzzlab/r2.conf` y `sudo nano /etc/fuzzlab/r2.conf`):

```
CUENTA=identificador de la cuenta de Cloudflare
BUCKET=nombre-del-bucket
LLAVE_ID=…
LLAVE_SECRETA=…
```

5. `fuzzlab respaldar` para probarlo. Abrir uno, en tu Mac: `age -d -i ~/fuzzlab-llave.txt archivo.age | tar -xz`.

## Qué falta

- **Fase 2:** propiedad con violaciones puestas a propósito, criptografía contra OpenSSL, parsers de red y el motor de estrés.
- **Fase 3:** servidores, diferencial entre versiones, wasm y ARM64, y el motor de IA. `--sin-ia` ya se acepta, pero hoy ninguna sesión usa IA.
