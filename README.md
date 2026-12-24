# 🔬 Fuzz Lab · Vemoris Software

> ⚠️ **Software propietario.** El código es visible solo por transparencia. Usar, ejecutar, copiar o modificar Fuzz Lab requiere **permiso previo y por escrito** de Vemoris Software. La autorización es gratis: ver [Licencia y permisos](#licencia-y-permisos) y [LICENSE](LICENSE).

Laboratorio de ataques automáticos de Vemoris. Bombardea nuestros proyectos con miles de entradas hostiles, día y noche, para encontrar cierres, cuelgues y errores antes que nadie. No usa IA: es fuerza bruta, y no cuesta nada.

## Objetivos

**Fuzz Lab Web** ([`web/`](web/README.md)) pone a prueba sitios y APIs: carga, OpenAPI, rutas expuestas y plantillas de seguridad.

**Fuzz Lab Universal** ([`universal/`](universal/README.md)) ataca cualquier programa en cualquier lenguaje, con cobertura real, diccionario automático, inyección dirigida y reducción de fallas.


| Proyecto | Carpeta | Automatización |
|---|---|---|
| **C-Forge** ([VemorisSoftware/cforge](https://github.com/VemorisSoftware/cforge)) | `objetivos/cforge/` | `.github/workflows/cforge.yml` |

**Fuzz Lab en el VPS** ([`vps/`](vps/README.md) · [English](vps/README.en.md)) ataca C-Forge por sesiones (`fuzzlab atacar 30m`) en un servidor propio, con cada caso encerrado en su caja.

## C-Forge: qué ataca

| Motor | Qué hace |
|---|---|
| **stdlib** | JSON, Base64, URL, CSV, regex (incluye ReDoS), XML (incluye entidades en cadena), Markdown, números, LZ4, Snappy, Zstd, zlib, PNG y textos con entradas aleatorias, mutadas y patológicas |
| **programas** | Programas de estrés generados: recursión profunda, enteros gigantes, memoria, closures, excepciones, a veces con el GC en estrés |
| **hilos** | Programas generados en los que 2 a 6 hilos modifican a la vez el mismo mapa, la misma lista y el mismo objeto (insertar, quitar, ordenar, recorrer, vaciar), la mitad con el GC en estrés. Falla: una señal, un cuelgue o una estructura que al final no cierra |
| **diferencial** | El mismo programa compilado normal y con `--release` debe dar exactamente lo mismo (encuentra errores del optimizador) |
| **mutaciones** | Programas reales de C-Forge con mutaciones, en el compilador y al ejecutar |
| **formato** | `cforge fmt` no debe caerse, romper un programa ni dar otro resultado si se pasa dos veces |
| **bytes** | Bytes aleatorios al compilador |
| **cruzadas** | Resultados incorrectos: propiedades que siempre deben cumplirse |
| **rendimiento** | Velocidad contra la corrida anterior y contra C, C++, Rust, Java, C#, JavaScript y TypeScript |
| **memoria** | Fugas: repite tareas 1000 y 4000 veces y vigila que la memoria no crezca sin control |
| **regresiones** | Vuelve a probar todas las fallas de corridas anteriores y marca ✅ arreglada, 🔴 sigue o 🚨 volvió a fallar |
| **bisección** | Para cada falla nueva, encuentra el commit exacto de C-Forge que la introdujo (`biseccion.sh`, segundos por falla) |
| **pruebas de regresión** | Cada falla arreglada pasa a ser una prueba de regresión mediante un PR automático al repo privado; se repasan en cada corrida |

### Fuzz Lab 2.0

- **Minimizador automático:** cada programa que falla se reduce solo al mínimo de líneas que sigue provocando la falla, y las fallas se agrupan por ese programa reducido (no por síntomas).
- **Cuelgue o lento:** distingue un programa bloqueado (sin usar CPU) de uno demasiado lento.
- **Sin procesos zombis:** al cortar un programa se cierra todo su árbol de procesos.
- **En paralelo:** varios trabajadores a la vez (uno por núcleo, hasta 4), con tope de memoria por programa.

## Límites y fallos en bibliotecas externas

- Cada programa atacado corre con **límite de memoria** (`MEMORIA_KB`, 3 GB),
  **de procesos** (`PROCESOS`, 4096) y **de tiempo** (20 a 90 s según el
  ataque). Agotarlos tiene que dar un error de C-Forge (`sin memoria`,
  recursión sin fin…): una señal del sistema es una falla.
- Un fallo **dentro del runtime de C-Forge** o en un programa de `tests/ffi`
  **bloquea siempre**.
- Un fallo **dentro de una biblioteca de C de terceros** (SDL, por ejemplo;
  C-Forge lo informa como «dentro de una función de C (extern)») deja de
  bloquear **solo si la versión anterior falla igual** con el mismo programa
  y los mismos límites. Para eso se pasa `CFORGE_ANTERIOR=/ruta/a/la/versión/anterior`
  (una copia compilada). Si el fallo es nuevo, o no se pasó una versión
  anterior, bloquea.
- Esos fallos **siempre aparecen en el reporte**, en la sección «Fallos
  dentro de bibliotecas externas», con el programa guardado en `casos/`.

## Cómo funciona

- Corre cada 6 horas, en tandas de 5,5 horas, sobre la última versión de `main` de C-Forge.
- 🔒 **Confidencial:** las vulnerabilidades encontradas nunca se publican. El reporte y los reproductores van solo a un repo privado de Vemoris Software.

**Para pararlo:** Settings → Secrets and variables → Actions → Variables → `FUZZ_LAB_ACTIVO` = `no`.

## Licencia y permisos

Fuzz Lab **no es de código abierto**, pero usarlo **es gratis**: solo necesitas nuestra autorización.

Para usarlo en tus proyectos, escríbenos a **contacto@vemoris.cl** y cuéntanos qué proyecto quieres poner a prueba. Validamos que sea tuyo y que no se usará con fines maliciosos y, si todo está en orden, te enviamos la autorización por escrito, sin costo.

Más información: [página de Fuzz Lab](https://vemorissoftware.com/fuzzlab/).

Aun con permiso, solo se puede usar contra sistemas propios o con autorización expresa de su dueño. Atacar sistemas de terceros sin autorización está prohibido.

## Correrlo a mano (solo con autorización)

```sh
git clone https://github.com/VemorisSoftware/cforge && make -C cforge build
CFORGE_DIR=cforge sh objetivos/cforge/fuzzlab.sh 30 salida   # 30 minutos
```
