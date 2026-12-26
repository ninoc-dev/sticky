// Offline paper-crumpling simulator (XPBD sheet, plastic hinges, self collision).
// Bakes one variant per seed into Resources/crumple<seed>.bin, which the app plays back.
// Build & run: see bake.sh
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <vector>
using namespace std;

struct V { float x, y, z; };
static inline V operator+(V a, V b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline V operator-(V a, V b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline V operator*(V a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float dot(V a, V b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline V cross(V a, V b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
static inline float len(V a) { return sqrtf(dot(a, a)); }
static inline V norm(V a) { float l = len(a); return l > 1e-12f ? a * (1 / l) : V{0, 0, 1}; }

const int N = 96, NV = N * N, FRAMES = 48;
const float H = 1.0f / (N - 1);
static inline int id(int i, int j) { return j * N + i; }

struct Dist { int a, b; float rest, comp; };
struct Hinge { int a, b, c, d; float rest; };   // edge a-b, opposite c and d
struct Tri { int a, b, c; };

static vector<Dist> dists;
static vector<Hinge> hinges;
static vector<Tri> tris;

static void build() {
  for (int j = 0; j < N; j++) for (int i = 0; i < N; i++) {
    if (i + 1 < N) dists.push_back({id(i, j), id(i + 1, j), H, 0});
    if (j + 1 < N) dists.push_back({id(i, j), id(i, j + 1), H, 0});
    if (i + 1 < N && j + 1 < N) {
      dists.push_back({id(i, j), id(i + 1, j + 1), H * sqrtf(2), 0});
      dists.push_back({id(i + 1, j), id(i, j + 1), H * sqrtf(2), 0});
      int p = id(i, j), q = id(i + 1, j), r = id(i, j + 1), s = id(i + 1, j + 1);
      if ((i + j) & 1) { tris.push_back({p, q, r}); tris.push_back({q, s, r}); hinges.push_back({q, r, p, s, 0}); }
      else { tris.push_back({p, q, s}); tris.push_back({p, s, r}); hinges.push_back({p, s, q, r, 0}); }
    }
  }
  // axis aligned hinges
  auto opp = [&](int i, int j, bool upperLeftSide, bool horizontal) { (void)i; (void)j; (void)upperLeftSide; (void)horizontal; return 0; };
  (void)opp;
  vector<vector<pair<int, int>>> edge(NV);
  for (auto &t : tris) {
    int v[3] = {t.a, t.b, t.c};
    for (int k = 0; k < 3; k++) {
      int a = v[k], b = v[(k + 1) % 3], c = v[(k + 2) % 3];
      int lo = min(a, b), hi = max(a, b), d = hi - lo;
      if (d != 1 && d != N) continue;
      bool found = false;
      for (auto &e : edge[lo]) if (e.first == hi) { hinges.push_back({lo, hi, e.second, c, 0}); found = true; }
      if (!found) edge[lo].push_back({hi, c});
    }
  }
  mt19937 g(1); shuffle(dists.begin(), dists.end(), g); shuffle(hinges.begin(), hinges.end(), g);
}

static float hingeAngle(const vector<V> &p, const Hinge &h, V *n1o = nullptr, V *n2o = nullptr) {
  V e = p[h.b] - p[h.a];
  V n1 = norm(cross(e, p[h.c] - p[h.a])), n2 = norm(cross(p[h.d] - p[h.a], e));
  float s = dot(cross(n1, n2), norm(e)), c = dot(n1, n2);
  if (n1o) { *n1o = n1; *n2o = n2; }
  return atan2f(s, c);
}

static void solveHinge(vector<V> &p, const Hinge &h, float k) {
  V e = p[h.b] - p[h.a]; float L = len(e); if (L < 1e-7f) return;
  V n1 = cross(e, p[h.c] - p[h.a]), n2 = cross(p[h.d] - p[h.a], e);
  float l1 = dot(n1, n1), l2 = dot(n2, n2); if (l1 < 1e-14f || l2 < 1e-14f) return;
  V u1 = n1 * (1 / sqrtf(l1)), u2 = n2 * (1 / sqrtf(l2));
  float ang = atan2f(dot(cross(u1, u2), e * (1 / L)), dot(u1, u2));
  float C = ang - h.rest; if (C > M_PI) C -= 2 * M_PI; if (C < -M_PI) C += 2 * M_PI;
  // standard dihedral gradients
  V gc = n1 * (-L / l1), gd = n2 * (-L / l2);
  float tc = dot(p[h.c] - p[h.a], e) / (L * L), td = dot(p[h.d] - p[h.a], e) / (L * L);
  V ga = gc * (-(1 - tc)) + gd * (-(1 - td)), gb = gc * (-tc) + gd * (-td);
  float w = dot(ga, ga) + dot(gb, gb) + dot(gc, gc) + dot(gd, gd); if (w < 1e-9f) return;
  float s = -k * C / w;
  float lim = 0.15f * H; float mx = max({len(ga), len(gb), len(gc), len(gd)}) * fabsf(s); if (mx > lim) s *= lim / mx;
  p[h.a] = p[h.a] + ga * s; p[h.b] = p[h.b] + gb * s; p[h.c] = p[h.c] + gc * s; p[h.d] = p[h.d] + gd * s;
}

static void solveDist(vector<V> &p, float k, float compress = 1) {
  for (auto &d : dists) {
    V e = p[d.b] - p[d.a]; float l = len(e); if (l < 1e-9f) continue;
    float c = l - d.rest; float kk = c < 0 ? k * compress : k;
    V g = e * (0.5f * kk * c / l); p[d.a] = p[d.a] + g; p[d.b] = p[d.b] - g;
  }
}

static void collide(vector<V> &p, vector<V> &prev, float d) {
  static vector<int> head, nxt(NV); const int M = 1 << 15; head.assign(M, -1);
  float inv = 1 / d;
  auto cell = [&](float v) { return (int)floorf(v * inv + 1000); };
  auto hsh = [&](int a, int b, int c) { return ((a * 73856093) ^ (b * 19349663) ^ (c * 83492791)) & (M - 1); };
  for (int i = 0; i < NV; i++) { int h = hsh(cell(p[i].x), cell(p[i].y), cell(p[i].z)); nxt[i] = head[h]; head[h] = i; }
  for (int i = 0; i < NV; i++) {
    int cx = cell(p[i].x), cy = cell(p[i].y), cz = cell(p[i].z);
    for (int a = -1; a <= 1; a++) for (int b = -1; b <= 1; b++) for (int c = -1; c <= 1; c++)
      for (int k = head[hsh(cx + a, cy + b, cz + c)]; k >= 0; k = nxt[k]) {
        if (k <= i) continue;
        int di = abs(i % N - k % N), dj = abs(i / N - k / N); if (di <= 1 && dj <= 1) continue;
        V e = p[k] - p[i]; float l2 = dot(e, e); if (l2 > d * d || l2 < 1e-14f) continue;
        float l = sqrtf(l2); V g = e * (0.5f * (d - l) / l * 0.8f);
        p[i] = p[i] - g; p[k] = p[k] + g;
        // friction between sheets
        V rel = (p[k] - prev[k]) - (p[i] - prev[i]); V n = e * (1 / l); V t = rel - n * dot(rel, n);
        p[i] = p[i] + t * 0.15f; p[k] = p[k] - t * 0.15f;
      }
  }
}

static vector<V> normals(const vector<V> &p) {
  vector<V> n(NV, V{0, 0, 0});
  for (auto &t : tris) { V c = cross(p[t.b] - p[t.a], p[t.c] - p[t.a]); n[t.a] = n[t.a] + c; n[t.b] = n[t.b] + c; n[t.c] = n[t.c] + c; }
  for (auto &v : n) v = norm(v);
  return n;
}

// Ambient occlusion for both paper sides, from depth buffers in many directions.
static void occlusion(const vector<V> &p, vector<uint8_t> &front, vector<uint8_t> &back) {
  const int D = 96, R = 220; auto n = normals(p);
  vector<float> f(NV, 0), b(NV, 0), fw(NV, 0), bw(NV, 0), z(R * R), sx(NV), sy(NV), sz(NV);
  for (int k = 0; k < D; k++) {
    float t = 1 - 2 * (k + 0.5f) / D, r = sqrtf(1 - t * t), ph = k * 2.39996323f; V d{r * cosf(ph), r * sinf(ph), t};
    V u = norm(fabsf(d.z) < 0.9f ? cross(d, V{0, 0, 1}) : cross(d, V{1, 0, 0})), w = cross(d, u);
    float ext = 0; for (int i = 0; i < NV; i++) { sx[i] = dot(p[i], u); sy[i] = dot(p[i], w); sz[i] = dot(p[i], d); ext = max(ext, max(fabsf(sx[i]), fabsf(sy[i]))); }
    float s = (R / 2 - 2) / ext; for (int i = 0; i < NV; i++) { sx[i] = sx[i] * s + R / 2; sy[i] = sy[i] * s + R / 2; }
    fill(z.begin(), z.end(), -1e9f);
    for (auto &q : tris) {
      float x0 = sx[q.a], y0 = sy[q.a], x1 = sx[q.b], y1 = sy[q.b], x2 = sx[q.c], y2 = sy[q.c];
      float ar = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0); if (fabsf(ar) < 1e-6f) continue;
      int ax = max(0, (int)floorf(min({x0, x1, x2}))), bx = min(R - 1, (int)ceilf(max({x0, x1, x2})));
      int ay = max(0, (int)floorf(min({y0, y1, y2}))), by = min(R - 1, (int)ceilf(max({y0, y1, y2})));
      for (int y = ay; y <= by; y++) for (int x = ax; x <= bx; x++) {
        float w0 = ((x1 - x) * (y2 - y) - (x2 - x) * (y1 - y)) / ar, w1 = ((x2 - x) * (y0 - y) - (x0 - x) * (y2 - y)) / ar, w2 = 1 - w0 - w1;
        if (w0 < -0.01f || w1 < -0.01f || w2 < -0.01f) continue;
        float zz = w0 * sz[q.a] + w1 * sz[q.b] + w2 * sz[q.c]; float &o = z[y * R + x]; if (zz > o) o = zz;
      }
    }
    for (int i = 0; i < NV; i++) {
      float c = dot(n[i], d), a = fabsf(c); int x = min(R - 1, max(0, (int)lroundf(sx[i]))), y = min(R - 1, max(0, (int)lroundf(sy[i])));
      float eps = H * 1.2f + 1.5f / s; float vis = sz[i] > z[y * R + x] - eps ? 1 : 0;
      if (c > 0) { f[i] += vis * a; fw[i] += a; } else { b[i] += vis * a; bw[i] += a; }
    }
  }
  auto blur = [&](vector<float> &v, vector<float> &w, vector<uint8_t> &o) {
    vector<float> q(NV); for (int i = 0; i < NV; i++) q[i] = v[i] / max(w[i], 1e-3f);
    o.resize(NV);
    for (int j = 0; j < N; j++) for (int i = 0; i < N; i++) { float s = 0, c = 0; for (int a = -1; a <= 1; a++) for (int e = -1; e <= 1; e++) { int x = i + a, y = j + e; if (x < 0 || y < 0 || x >= N || y >= N) continue; float g = (a ? 1 : 2) * (e ? 1 : 2); s += q[id(x, y)] * g; c += g; } o[id(i, j)] = (uint8_t)lroundf(min(1.f, s / c) * 255); }
  };
  blur(f, fw, front); blur(b, bw, back);
}

struct Snap { vector<V> p; };

int main(int argc, char **argv) {
  int seed = atoi(argv[1]); string out = argv[2]; mt19937 rng(seed * 7919 + 3); uniform_real_distribution<float> U(-1, 1);
  build();
  vector<V> p(NV), prev(NV), vel(NV, V{0, 0, 0});
  float ph[12]; for (float &f : ph) f = U(rng) * 3.14f;
  auto wave = [&](float x, float y, int o) { return sinf(x * 5.1f + y * 2.3f + ph[o]) + sinf(-x * 3.2f + y * 6.3f + ph[o + 1]) + 0.6f * sinf(x * 9 + y * 8 + ph[o + 2]) + 0.4f * sinf(x * 15 - y * 13 + ph[o + 3]); };
  for (int j = 0; j < N; j++) for (int i = 0; i < N; i++) { float x = i * H - 0.5f, y = j * H - 0.5f; p[id(i, j)] = {x, y, 0.0004f * wave(x, y, 0)}; }
  vector<Snap> snaps; snaps.push_back({p});
  const int SUB = 110; const float dt = 1.0f / 60 / SUB;
  // slowly turning squash axes make the ball irregular, like hands do
  V ax1 = norm({U(rng), U(rng), U(rng) * .6f}), ax2 = norm({U(rng), U(rng), U(rng)});
  for (int f = 1; f < FRAMES; f++) {
    for (int s = 0; s < SUB; s++) {
      float T = (f - 1 + (float)s / SUB) / (FRAMES - 1);
      float sq = min(1.f, T / 0.86f); float e = 1 - powf(1 - sq, 1.7f);
      float R = 0.74f + (0.172f - 0.74f) * e; bool release = T > 0.86f;
      if (release) R = 0.172f + 0.05f * (T - 0.86f) / 0.14f;
      float push = T < 0.3f ? 5.5f * sinf(T / 0.3f * 3.1416f) : 0;
      for (int i = 0; i < NV; i++) {
        float x = (i % N) * H - .5f, y = (i / N) * H - .5f;
        vel[i].z += dt * push * wave(x, y, 4); vel[i] = vel[i] * (1 - 5 * dt);
        prev[i] = p[i]; p[i] = p[i] + vel[i] * dt;
      }
      for (int it = 0; it < 2; it++) {
        solveDist(p, 0.9f);
        if (it == 0) for (auto &h : hinges) solveHinge(p, h, 0.05f);
      }
      if (s % 2 == 0) collide(p, prev, H * 0.86f);
      for (int i = 0; i < NV; i++) {
        V q = p[i]; float a = dot(q, ax1), b = dot(q, ax2);
        float l = sqrtf(dot(q, q) + 0.35f * a * a * e - 0.18f * b * b * e);
        if (l > R) p[i] = q * (1 - 0.35f * (1 - R / l));
      }
      for (int i = 0; i < NV; i++) { vel[i] = (p[i] - prev[i]) * (1 / dt); float v = len(vel[i]); if (v > 4) vel[i] = vel[i] * (4 / v); }
      if (s % 10 == 0) for (auto &h : hinges) { // plastic folding
        float a = hingeAngle(p, h), c = a - h.rest; const float yield = 0.22f;
        if (fabsf(c) > yield && fabsf(c) < 3) h.rest += (c > 0 ? c - yield : c + yield) * 0.35f;
        h.rest = max(-2.6f, min(2.6f, h.rest));
      }
    }
    snaps.push_back({p});
    if (f % 8 == 0) { float m = 0, st = 0; for (auto &v : p) m = max(m, len(v)); for (auto &d : dists) st = max(st, len(p[d.a] - p[d.b]) / d.rest); fprintf(stderr, "seed %d frame %d radius %.3f stretch %.2f\n", seed, f, m, st); }
  }
  // Centre the ball
  // --- crease memory: how hard each vertex was folded
  vector<float> crease(NV, 0);
  for (auto &h : hinges) { float a = fabsf(h.rest); for (int v : {h.a, h.b}) crease[v] = max(crease[v], a); }
  // --- unfolded relief: flat sheet that still wants part of its folds
  vector<Hinge> saved = hinges; for (auto &h : hinges) { float a = h.rest; float s = fabsf(a) < 0.25f ? 0 : 1; h.rest = s * 0.50f * tanhf(a * 0.9f); }
  vector<V> q(NV); for (int j = 0; j < N; j++) for (int i = 0; i < N; i++) q[id(i, j)] = {i * H - .5f, j * H - .5f, 0};
  vector<V> flat = q; vector<V> qv(NV, V{0, 0, 0});
  for (int s = 0; s < 6000; s++) {
    vector<V> &x = q; float relax = s < 4500 ? 0.06f : 0.02f;
    for (int i = 0; i < NV; i++) { prev[i] = x[i]; x[i] = x[i] + qv[i] * 0.97f; x[i].z *= 0.9995f; }
    for (auto &h : hinges) solveHinge(x, h, relax);
    solveDist(x, 0.9f); solveDist(x, 0.9f);
    for (int i = 0; i < NV; i++) { V d = flat[i] - x[i]; x[i].x += d.x * 0.0006f; x[i].y += d.y * 0.0006f; if (fabsf(x[i].z) > 0.05f) x[i].z *= 0.98f; qv[i] = x[i] - prev[i]; }
  }
  { float lo = 1e9, hi = -1e9; double m = 0; for (auto &v : q) { lo = min(lo, v.z); hi = max(hi, v.z); m += v.z; } m /= NV; for (auto &v : q) v.z -= m; fprintf(stderr, "relief z %.4f..%.4f\n", lo, hi); }

  // --- write: magic, N, frames(+relief), then per frame int16 xyz + ao front/back, then crease bytes
  snaps.push_back({q});
  FILE *o = fopen(out.c_str(), "wb"); uint32_t hd[3] = {0x504d5243, (uint32_t)N, (uint32_t)snaps.size()}; fwrite(hd, 4, 3, o);
  for (auto &s : snaps) {
    vector<uint8_t> a, b; occlusion(s.p, a, b);
    for (int i = 0; i < NV; i++) {
      auto c = [](float v) { return (int16_t)lroundf(max(-1.f, min(1.f, v)) * 32767); };
      int16_t v[3] = {c(s.p[i].x), c(s.p[i].y), c(s.p[i].z)}; fwrite(v, 2, 3, o); uint8_t t[2] = {a[i], b[i]}; fwrite(t, 1, 2, o);
    }
  }
  for (float c : crease) { uint8_t b = (uint8_t)(min(1.f, max(0.f, (c - 0.3f) / 1.4f)) * 255); fwrite(&b, 1, 1, o); }
  fclose(o);
}
