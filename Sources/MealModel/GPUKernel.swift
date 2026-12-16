let gpuKernelSource = """
#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

#define NTEX 64
#define PI 3.14159265358979f

struct Tri { float4 n0, n1, n2, tg, bt, uv01, uv2m; };
struct Mat { float4 colorRough, emitMetal, tintTransmit, coat, misc, tex, kind; };
struct Light { float4 cR, uRect, vVis, nPower, L; };
struct Uni { float4 camPos, camF, camR, camU, envTop, envBottom, params, sigma; uint4 dims; };
struct Hit { float t; int tri; float u; float v; };

#define SCENE_ARGS primitive_acceleration_structure accel, const device float4 *verts, const device Tri *tris, const device Mat *mats, const device Light *lights, constant Uni &U, thread const array<texture2d<float>, NTEX> &texs
#define SCENE accel, verts, tris, mats, lights, U, texs

constexpr sampler smp(address::repeat, filter::linear);

static float rf(thread uint &s) {
    s = s * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28) + 4u)) ^ s) * 277803737u;
    w = (w >> 22) ^ w;
    return float(w >> 8) * (1.0f / 16777216.0f);
}

static float3 safeN(float3 v) {
    float l = length(v);
    return l > 1e-12f ? v / l : float3(0, 1, 0);
}

static float hash3(int x, int y, int z) {
    uint h = uint(x) * 374761393u + uint(y) * 668265263u + uint(z) * 2246822519u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h ^= h >> 16;
    return float(h & 0xFFFFFFu) / float(0xFFFFFF);
}

static float vnoise(float3 p) {
    float3 f = floor(p);
    int ix = int(f.x), iy = int(f.y), iz = int(f.z);
    float3 t = p - f;
    t = t * t * (3.0f - 2.0f * t);
    float x00 = mix(hash3(ix, iy, iz), hash3(ix + 1, iy, iz), t.x);
    float x10 = mix(hash3(ix, iy + 1, iz), hash3(ix + 1, iy + 1, iz), t.x);
    float x01 = mix(hash3(ix, iy, iz + 1), hash3(ix + 1, iy, iz + 1), t.x);
    float x11 = mix(hash3(ix, iy + 1, iz + 1), hash3(ix + 1, iy + 1, iz + 1), t.x);
    return mix(mix(x00, x10, t.y), mix(x01, x11, t.y), t.z);
}

static float3 texel(thread const array<texture2d<float>, NTEX> &texs, float idx, float2 uv) {
    return texs[int(idx)].sample(smp, float2(uv.x, 1.0f - uv.y), level(0)).xyz;
}

static Hit intersectScene(SCENE_ARGS, float3 o, float3 d, float tMax) {
    ray r;
    r.origin = o; r.direction = d; r.min_distance = 1e-6f; r.max_distance = tMax;
    intersector<triangle_data> it;
    auto res = it.intersect(r, accel);
    Hit h; h.t = tMax; h.tri = -1; h.u = 0; h.v = 0;
    if (res.type != intersection_type::none) {
        h.t = res.distance; h.tri = int(res.primitive_id);
        h.u = res.triangle_barycentric_coord.x; h.v = res.triangle_barycentric_coord.y;
    }
    return h;
}

static float3 triCross(const device float4 *verts, int k) {
    float3 a = verts[k * 3].xyz;
    return cross(verts[k * 3 + 1].xyz - a, verts[k * 3 + 2].xyz - a);
}

static float lightHit(const device Light *lights, int count, float3 o, float3 d, float tMax, thread int &which) {
    float bt = tMax; which = -1;
    for (int i = 0; i < count; i++) {
        Light l = lights[i];
        if (l.vVis.w < 0.5f) continue;
        if (l.uRect.w > 0.5f) {
            float dn = dot(d, l.nPower.xyz);
            if (dn >= -1e-6f) continue;
            float t = dot(l.cR.xyz - o, l.nPower.xyz) / dn;
            if (t <= 1e-5f || t >= bt) continue;
            float3 p = o + d * t - l.cR.xyz;
            float lu = dot(l.uRect.xyz, l.uRect.xyz), lv = dot(l.vVis.xyz, l.vVis.xyz);
            if (abs(dot(p, l.uRect.xyz)) <= lu && abs(dot(p, l.vVis.xyz)) <= lv) { bt = t; which = i; }
        } else {
            float3 oc = o - l.cR.xyz;
            float b = dot(oc, d), c = dot(oc, oc) - l.cR.w * l.cR.w;
            float disc = b * b - c;
            if (disc <= 0) continue;
            float t = -b - sqrt(disc);
            if (t > 1e-5f && t < bt) { bt = t; which = i; }
        }
    }
    return bt;
}

static float3 transmittance(SCENE_ARGS, float3 o, float3 d, float dist, bool liquid, bool ice) {
    float3 tr = float3(1);
    float3 origin = o;
    float remaining = dist;
    bool inLiquid = liquid, inIce = ice;
    for (int i = 0; i < 12; i++) {
        Hit h = intersectScene(SCENE, origin, d, remaining);
        if (inLiquid && !inIce) tr *= exp(-U.sigma.xyz * min(h.t, remaining));
        if (h.tri < 0) return tr;
        Mat m = mats[int(tris[h.tri].uv2m.z)];
        int kind = int(m.kind.x);
        if (kind == 1) {
            tr *= m.tintTransmit.xyz * m.tintTransmit.w;
        } else if (kind == 2) {
            tr *= 0.9f;
            if (m.kind.y > 0.5f) inIce = dot(triCross(verts, h.tri), d) < 0;
        } else if (kind == 3) {
            inLiquid = dot(triCross(verts, h.tri), d) < 0;
            tr *= 0.95f;
        } else if (kind == 4) {
            tr *= m.tintTransmit.xyz * m.tintTransmit.w * 0.45f;
        } else {
            return float3(0);
        }
        if (tr.x + tr.y + tr.z < 0.003f) return float3(0);
        origin += d * (h.t + 2e-5f);
        remaining -= h.t + 2e-5f;
        if (remaining <= 0) return tr;
    }
    return float3(0);
}

static void basis(float3 n, thread float3 &t, thread float3 &b) {
    float s = n.z < 0 ? -1.0f : 1.0f;
    float a = -1.0f / (s + n.z);
    float bb = n.x * n.y * a;
    t = float3(1 + s * n.x * n.x * a, s * bb, -s * n.x);
    b = float3(bb, s + n.y * n.y * a, -n.y);
}

static float schlick(float f0, float c) {
    float m = 1 - clamp(c, 0.0f, 1.0f);
    float m2 = m * m;
    return f0 + (1 - f0) * m2 * m2 * m;
}

static float g1(float nx, float a2) { return 2 * nx / (nx + sqrt(a2 + (1 - a2) * nx * nx)); }

static float lightPdf(const device Light *lights, int count, int li, float3 from, float3 d, float t) {
    float total = 0, mine = 0;
    for (int i = 0; i < count; i++) {
        float3 dc = lights[i].cR.xyz - from;
        float w = lights[i].nPower.w / max(dot(dc, dc), 0.01f);
        total += w;
        if (i == li) mine = w;
    }
    if (total <= 0) return 0;
    Light l = lights[li];
    if (l.uRect.w > 0.5f) {
        float cl = -dot(d, l.nPower.xyz);
        if (cl <= 1e-5f) return 0;
        return mine / total * t * t / (cl * 4 * length(l.uRect.xyz) * length(l.vVis.xyz));
    }
    float3 sn = (from + d * t - l.cR.xyz) / l.cR.w;
    float cl = -dot(d, sn);
    if (cl <= 1e-5f) return 0;
    return mine / total * t * t / (cl * 2 * PI * l.cR.w * l.cR.w);
}

static bool sampleLight(const device Light *lights, int count, float3 p, thread uint &rng, thread float3 &wi, thread float &dist, thread float3 &Li, thread float &pdf) {
    if (count == 0) return false;
    float total = 0;
    float w[24];
    for (int i = 0; i < count; i++) {
        float3 dc = lights[i].cR.xyz - p;
        w[i] = lights[i].nPower.w / max(dot(dc, dc), 0.01f);
        total += w[i];
    }
    if (total <= 0) return false;
    float x = rf(rng) * total;
    int pick = count - 1;
    for (int i = 0; i < count; i++) { if (x < w[i]) { pick = i; break; } x -= w[i]; }
    Light l = lights[pick];
    float prob = w[pick] / total;
    if (l.uRect.w > 0.5f) {
        float a = 2 * rf(rng) - 1;
        float b = 2 * rf(rng) - 1;
        float3 q = l.cR.xyz + l.uRect.xyz * a + l.vVis.xyz * b;
        float3 to = q - p;
        float d2 = dot(to, to);
        dist = sqrt(d2);
        wi = to / dist;
        float cl = -dot(wi, l.nPower.xyz);
        if (cl <= 0) return false;
        float area = 4 * length(l.uRect.xyz) * length(l.vVis.xyz);
        Li = l.L.xyz * (cl * area / d2 / prob);
        pdf = l.vVis.w > 0.5f ? prob * d2 / (cl * area) : 1e9f;
        return true;
    }
    float z = 2 * rf(rng) - 1;
    float phi = 2 * PI * rf(rng);
    float r = sqrt(max(0.0f, 1 - z * z));
    float3 sn = float3(r * cos(phi), z, r * sin(phi));
    if (dot(sn, p - l.cR.xyz) < 0) sn = -sn;
    float3 q = l.cR.xyz + sn * l.cR.w;
    float3 to = q - p;
    float d2 = dot(to, to);
    float dd = sqrt(d2);
    wi = to / dd;
    float cl = -dot(wi, sn);
    if (cl <= 0) return false;
    float area = 2 * PI * l.cR.w * l.cR.w;
    dist = dd - 1e-4f;
    Li = l.L.xyz * (cl * area / d2 / prob);
    pdf = prob * d2 / (cl * area);
    return true;
}

static float3 sphereDir(thread uint &rng) {
    float z = 2 * rf(rng) - 1;
    float phi = 2 * PI * rf(rng);
    float r = sqrt(max(0.0f, 1 - z * z));
    return float3(r * cos(phi), z, r * sin(phi));
}

static float3 cosineDir(float3 n, thread uint &rng) {
    float3 t, b;
    basis(n, t, b);
    float u = rf(rng);
    float phi = 2 * PI * rf(rng);
    float r = sqrt(u);
    return normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0.0f, 1 - u)));
}

static float3 sampleGGX(float3 d, float3 n, float rough, thread uint &rng) {
    float a = rough * rough;
    float u = rf(rng);
    float phi = 2 * PI * rf(rng);
    float ct = sqrt((1 - u) / (1 + (a * a - 1) * u));
    float st = sqrt(max(0.0f, 1 - ct * ct));
    float3 t, b;
    basis(n, t, b);
    float3 hv = normalize(t * (st * cos(phi)) + b * (st * sin(phi)) + n * ct);
    return normalize(d - hv * (2 * dot(d, hv)));
}

static float3 radiance(SCENE_ARGS, float3 o, float3 d, thread uint &rng, thread float3 &fn, thread float3 &fa, thread float &fz) {
    int lightCount = int(U.dims.w);
    float3 thr = float3(1), rad = float3(0);
    bool spec = true, diffused = false, inLiquid = false, inIce = false;
    float3 lastThin = float3(1e9f);
    float misPdf = 0;
    float3 misFrom = float3(0);
    float iceTravel = 0;
    int depth = 0, steps = 0;
    while (depth < 9 && steps < 40) {
        steps += 1;
        Hit h = intersectScene(SCENE, o, d, 1e30f);
        int li;
        float lt = lightHit(lights, lightCount, o, d, h.t, li);
        float near = min(h.t, lt);
        if (inLiquid && !inIce) thr *= exp(-U.sigma.xyz * min(near, 1.0f));
        if (steps == 1) { fz = min(near, 20.0f); fa = float3(1); }
        if (inIce) {
            float s = max(0.004f - iceTravel, 0.0f) - log(max(rf(rng), 1e-6f)) * 0.2f;
            iceTravel += min(near, s);
            if (s < near) {
                float3 q = o + d * s;
                thr *= float3(0.97f, 0.975f, 0.98f);
                float3 wi, Li; float dist, pl;
                if (sampleLight(lights, lightCount, q, rng, wi, dist, Li, pl)) {
                    float3 tr = transmittance(SCENE, q, wi, dist, inLiquid, true);
                    rad += thr * Li * tr * (0.25f / PI);
                }
                d = sphereDir(rng);
                o = q;
                spec = false; diffused = true; misPdf = 0;
                depth += 1;
                continue;
            }
        }
        if (li >= 0) {
            if (spec && !diffused) {
                rad += thr * lights[li].L.xyz;
            } else if (misPdf > 0) {
                float pl = lightPdf(lights, lightCount, li, misFrom, d, length(o + d * lt - misFrom));
                rad += thr * lights[li].L.xyz * (misPdf * misPdf / (misPdf * misPdf + pl * pl));
            }
            break;
        }
        if (h.tri < 0) {
            rad += thr * mix(U.envBottom.xyz, U.envTop.xyz, clamp(d.y * 0.5f + 0.5f, 0.0f, 1.0f));
            break;
        }
        int k = h.tri;
        Tri T = tris[k];
        Mat m = mats[int(T.uv2m.z)];
        int kind = int(m.kind.x);
        bool displaces = m.kind.y > 0.5f;
        float w0 = 1 - h.u - h.v;
        float3 p = o + d * h.t;
        float2 uv = T.uv01.xy * w0 + T.uv01.zw * h.u + T.uv2m.xy * h.v;
        float3 ng = safeN(triCross(verts, k));
        float3 ns = safeN(T.n0.xyz * w0 + T.n1.xyz * h.u + T.n2.xyz * h.v);
        bool front = dot(ng, d) < 0;
        if (dot(ng, ns) < 0) ns = -ns;
        float3 nsGeo = ns;
        if (m.tex.z >= 0 && dot(T.tg.xyz, T.tg.xyz) > 0.5f) {
            float3 c = texel(texs, m.tex.z, uv) * 2 - 1;
            ns = safeN(ns * max(c.z, 0.05f) + (T.tg.xyz * c.x + T.bt.xyz * c.y) * m.coat.w);
        }
        if (!front) { ng = -ng; ns = -ns; }
        if (dot(ns, d) > -1e-4f) ns = ng;
        if (steps == 1) fn = nsGeo;

        if (kind == 2 || kind == 3) {
            bool entering = front;
            float outside = 1;
            if (kind == 2 && displaces && inLiquid) outside = 1.33f;
            float ior = m.coat.z;
            float eta = entering ? outside / ior : ior / outside;
            float cosi = min(-dot(d, ns), 1.0f);
            float sin2t = eta * eta * (1 - cosi * cosi);
            float F = 1, cost = 0;
            if (sin2t < 1) {
                cost = sqrt(1 - sin2t);
                float rs = (eta * cosi - cost) / (eta * cosi + cost), rp = (eta * cost - cosi) / (eta * cost + cosi);
                F = 0.5f * (rs * rs + rp * rp);
                float3 dl = p - lastThin;
                if (kind == 3 && dot(dl, dl) < 4e-6f) F *= 0.08f;
            }
            if (rf(rng) < F) {
                d = normalize(d + ns * (2 * cosi));
                o = p + ng * 2e-5f;
            } else {
                d = normalize(d * eta + ns * (eta * cosi - cost));
                o = p - ng * 2e-5f;
                if (kind == 3) { inLiquid = entering; } else if (displaces) { inIce = entering; iceTravel = 0; }
            }
            spec = true; misPdf = 0;
            depth += (steps > 12 ? 1 : 0);
            continue;
        }

        float3 albedo = m.colorRough.xyz;
        if (m.tex.x >= 0) albedo = texel(texs, m.tex.x, uv);
        albedo *= m.misc.y;
        float rough = m.colorRough.w;
        if (m.tex.y >= 0) rough = texel(texs, m.tex.y, uv).x;
        rough = clamp(rough, 0.02f, 1.0f);
        float3 emit = m.emitMetal.xyz;
        if (emit.x + emit.y + emit.z > 0) {
            float3 e = emit;
            if (m.tex.w >= 0) e *= texel(texs, m.tex.w, uv);
            float em = max(e.x, max(e.y, e.z));
            if (diffused && em > 2) e *= 2 / em;
            rad += thr * e;
        }
        float metal = m.emitMetal.w;
        float nv = max(-dot(d, ns), 1e-4f);
        if (steps == 1 && (kind == 0 || kind == 4) && metal < 0.5f) fa = albedo;

        if (kind == 1) {
            float F = inLiquid ? 0.0f : schlick(0.04f, nv);
            lastThin = p;
            float tmit = m.tintTransmit.w;
            float fog = m.misc.z;
            float mist = fog > 0 && !inLiquid ? smoothstep(0.009f, 0.022f, p.y) * (1 - smoothstep(fog - 0.012f, fog, p.y)) : 0;
            tmit = mix(tmit, 0.972f, mist);
            float x = rf(rng);
            if (x < F) {
                float3 wi = sampleGGX(d, ns, fog > 0 ? rough + 0.125f * mist : 0.025f, rng);
                d = dot(wi, ng) > 0 ? wi : reflect(d, ng);
                o = p + ng * 2e-5f;
                spec = true; misPdf = 0;
                depth += 1;
                continue;
            }
            if (x < F + (1 - F) * tmit) {
                thr *= m.tintTransmit.xyz;
                o = p - ng * 2e-5f;
                continue;
            }
        }

        float3 side = ng, nrm = ns;
        float coat = m.coat.x, coatRough = m.coat.y, sss = m.misc.x, wet = m.misc.w;
        if (kind == 4 && rf(rng) < m.tintTransmit.w) {
            side = -ng; nrm = -ns;
            thr *= m.tintTransmit.xyz;
        } else {
            bool coatPick = false;
            if (coat > 0 && !diffused && coatRough > 0.12f) {
                coatPick = rf(rng) < coat * schlick(0.14f, nv);
                if (coatPick) {
                    rough = coatRough;
                    if (wet > 0) {
                        float3 q = p * 2400;
                        float3 b = safeN(ns + float3(vnoise(q) - 0.5f, vnoise(q + float3(17, 5, 3)) - 0.5f, vnoise(q + float3(3, 31, 11)) - 0.5f) * wet);
                        if (dot(b, d) < -0.02f) ns = b;
                    }
                }
            } else if (coat > 0 && !diffused && rf(rng) < coat * schlick(0.04f, nv)) {
                float3 wi = sampleGGX(d, ns, coatRough, rng);
                if (dot(wi, ng) <= 0) break;
                d = wi; o = p + ng * 2e-5f; spec = true; misPdf = 0; depth += 1;
                continue;
            }
            bool isMetal = rf(rng) < metal;
            bool glossy = coatPick || isMetal;
            if (!glossy) glossy = rf(rng) < schlick(0.04f, nv);
            if (glossy) {
                if (diffused) rough = max(rough, 0.4f);
                float a = rough * rough, a2 = a * a;
                if (rough > 0.12f) {
                    float3 wi, Li; float dist, pl;
                    if (sampleLight(lights, lightCount, p, rng, wi, dist, Li, pl)) {
                        float nl = dot(wi, ns);
                        if (nl > 0 && dot(wi, ng) > 0) {
                            float3 hv = normalize(wi - d);
                            float nh = max(dot(ns, hv), 0.0f);
                            float dd = nh * nh * (a2 - 1) + 1;
                            float D = a2 / (PI * dd * dd);
                            float G = g1(nl, a2) * g1(nv, a2);
                            float f = D * G / (4 * nv);
                            float pb = D * nh / (4 * max(-dot(d, hv), 1e-4f));
                            f = min(f, 40.0f) * (pl * pl / (pl * pl + pb * pb));
                            float3 tr = transmittance(SCENE, p + ng * 2e-5f, wi, dist, false, false);
                            if (tr.x + tr.y + tr.z > 0) rad += thr * (isMetal ? albedo : float3(1)) * Li * tr * f;
                        }
                    }
                }
                float3 wi = sampleGGX(d, ns, rough, rng);
                float nl = dot(wi, ns);
                if (nl <= 0 || dot(wi, ng) <= 0) break;
                float3 hv = normalize(wi - d);
                float vh = max(-dot(d, hv), 1e-4f), nh = max(dot(ns, hv), 1e-4f);
                float wgt = min(g1(nl, a2) * g1(nv, a2) * vh / (nv * nh), 2.5f);
                thr *= (isMetal ? albedo + (1 - albedo) * schlick(0, vh) : float3(1)) * wgt;
                float dd2 = nh * nh * (a2 - 1) + 1;
                misPdf = a2 / (PI * dd2 * dd2) * nh / (4 * vh);
                misFrom = p;
                d = wi; o = p + ng * 2e-5f;
                spec = rough <= 0.12f;
                depth += 1;
                continue;
            }
            if (sss > 0 && rf(rng) < sss) {
                side = -ng; nrm = -ns;
                o = p - ng * 2e-5f;
                float3 q = o;
                float3 dir = cosineDir(nrm, rng);
                bool out = false;
                for (int i = 0; i < 24; i++) {
                    float free = -log(max(rf(rng), 1e-6f)) * 0.0022f;
                    Hit hh = intersectScene(SCENE, q, dir, free);
                    if (hh.tri >= 0) {
                        float3 gg = safeN(triCross(verts, hh.tri));
                        float3 exitN = dot(gg, dir) > 0 ? gg : -gg;
                        q = q + dir * hh.t + exitN * 2e-5f;
                        side = exitN; nrm = exitN;
                        out = true;
                        break;
                    }
                    q += dir * free;
                    thr *= float3(0.985f, 0.93f, 0.78f);
                    dir = sphereDir(rng);
                }
                if (!out) break;
                thr *= albedo;
                misPdf = 0;
                float3 wi, Li; float dist, pl;
                if (sampleLight(lights, lightCount, q, rng, wi, dist, Li, pl)) {
                    float nl = dot(wi, nrm);
                    if (nl > 0) {
                        float3 tr = transmittance(SCENE, q, wi, dist, false, false);
                        rad += thr * Li * tr * (nl / PI);
                    }
                }
                d = cosineDir(nrm, rng);
                o = q;
                spec = false; diffused = true;
                depth += 1;
                continue;
            }
        }

        thr *= albedo;
        float3 origin = p + side * 2e-5f;
        misPdf = 0;
        float3 wi, Li; float dist, pl;
        if (sampleLight(lights, lightCount, origin, rng, wi, dist, Li, pl)) {
            float nl = dot(wi, nrm);
            if (nl > 0 && dot(wi, side) > 0) {
                float3 tr = transmittance(SCENE, origin, wi, dist, false, false);
                if (tr.x + tr.y + tr.z > 0) rad += thr * Li * tr * (nl / PI);
            }
        }
        d = cosineDir(nrm, rng);
        if (dot(d, side) <= 0) break;
        o = origin;
        spec = false; diffused = true;
        depth += 1;
        if (depth > 3) {
            float q = min(max(thr.x, max(thr.y, thr.z)), 0.95f);
            if (rf(rng) > q) break;
            thr /= q;
        }
    }
    return rad;
}

kernel void tracePass(uint2 gid [[thread_position_in_grid]],
                      primitive_acceleration_structure accel [[buffer(0)]],
                      const device float4 *verts [[buffer(1)]],
                      const device Tri *tris [[buffer(2)]],
                      const device Mat *mats [[buffer(3)]],
                      const device Light *lights [[buffer(4)]],
                      constant Uni &U [[buffer(5)]],
                      device float4 *outColor [[buffer(6)]],
                      device float4 *outNormal [[buffer(7)]],
                      device float4 *outAlbedo [[buffer(8)]],
                      array<texture2d<float>, NTEX> texs [[texture(0)]]) {
    uint w = U.dims.x, hgt = U.dims.y;
    if (gid.x >= w || gid.y >= hgt) return;
    uint idx = gid.y * w + gid.x;
    uint rng = (idx * 9781u + U.dims.z * 6271u) ^ 0x9E3779B9u;
    rf(rng); rf(rng);
    float tanH = U.params.x, aspect = U.params.y, focus = U.params.z, clampLevel = U.params.w;
    float jx = rf(rng);
    float jy = rf(rng);
    float px = ((float(gid.x) + jx) / float(w) * 2 - 1) * tanH * aspect;
    float py = (1 - (float(gid.y) + jy) / float(hgt) * 2) * tanH;
    float3 origin = U.camPos.xyz;
    float3 fp = origin + (U.camF.xyz + U.camR.xyz * px + U.camU.xyz * py) * focus;
    float3 fn = float3(0), fa = float3(1);
    float fz = 20;
    float3 c = radiance(SCENE, origin, normalize(fp - origin), rng, fn, fa, fz);
    if (any(isnan(c)) || any(isinf(c))) c = float3(0);
    float mx = max(c.x, max(c.y, c.z));
    if (mx > clampLevel) c *= clampLevel / mx;
    outColor[idx] += float4(c, 0);
    outNormal[idx] += float4(fn, fz);
    outAlbedo[idx] += float4(fa, 0);
}
"""
