// objetivos/cforge/lenguajes/nativo_vs.cpp — la versión en C++ de
// benchmarks/nativo_vs del repositorio cforge (mismas pruebas que bench.cfv).
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <vector>
static double ms() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
static int64_t fib(int64_t n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
static int64_t primos(int64_t n) {
  int64_t cantidad = 0;
  for (int64_t c = 2; c <= n; c++) {
    bool primo = true;
    for (int64_t d = 2; d * d <= c && primo; d++) if (c % d == 0) primo = false;
    if (primo) cantidad++;
  }
  return cantidad;
}
static std::vector<uint8_t> datos;
static int64_t adler() {
  int64_t a = 1, b = 0;
  for (uint8_t x : datos) { a = (a + x) % 65521; b = (b + a) % 65521; }
  return b * 65536 + a;
}
static int64_t bucle_suma(int64_t n) { int64_t s = 0; for (int64_t i = 0; i < n; i++) s = (s * 31 + i % 7) % 1000000007; return s; }
static int64_t ordenar_lcg(int64_t n) {
  std::vector<int64_t> l; int64_t x = 12345;
  for (int64_t i = 0; i < n; i++) { x = (x * 1103515245 + 12345) % 2147483648LL; l.push_back(x); }
  std::sort(l.begin(), l.end());
  return l[0] + l[n / 2] + l[n - 1];
}
// Barreras: que el compilador no saque el cálculo fuera de la zona medida
// (clang++ lo hacía con las funciones sin efectos y medía 0 ms).
template <class F> static void medir(const char *nombre, F f) {
  double mejor = -1; int64_t r = 0;
  for (int i = 0; i < 3; i++) { double a = ms(); __asm__ volatile("" : : : "memory"); r = f(); __asm__ volatile("" : "+r"(r) : : "memory"); double t = ms() - a; if (mejor < 0 || t < mejor) mejor = t; }
  std::printf("BENCH %s %.0f %lld\n", nombre, mejor, (long long)r);
}
int main() {
  datos.resize(16777216);
  for (int64_t k = 0; k < (int64_t)datos.size(); k++) datos[k] = (k * 7 + 3) % 256;
  volatile int64_t arg = 38, argp = 1000000, args = 100000000, argo = 1000000;
  medir("fib", [&] { return fib(arg); });
  medir("primos", [&] { return primos(argp); });
  medir("adler", [&] { return adler(); });
  medir("bucle_suma", [&] { return bucle_suma(args); });
  medir("ordenar", [&] { return ordenar_lcg(argo); });
}
