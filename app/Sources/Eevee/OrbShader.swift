enum OrbShader {
    static let source = """
#include <metal_stdlib>
using namespace metal;

struct U { float4 color; float2 look, left, right; float shut, curve, squash, tilt, shape, time, brow, heart; };
struct V { float4 pos [[position]]; float2 uv; };

vertex V orb_vertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2 - 1, 0, 1), p * 2 - 1 };
}

static float2 turn(float2 p, float a) { return float2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a)); }
static float box(float2 p, float2 half_, float r) { float2 q = abs(p) - half_ + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }
static float join(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }

static float body(float2 p, int shape) {
    if (shape == 0) return length(p) - 0.82;
    if (shape == 1) {
        float d = box(p - float2(0, -0.30), float2(0.86, 0.44), 0.44);
        d = join(d, length(p - float2(-0.40, 0.08)) - 0.36, 0.16);
        d = join(d, length(p - float2(0.46, 0.02)) - 0.34, 0.16);
        return join(d, length(p - float2(0.04, 0.24)) - 0.48, 0.16);
    }
    if (shape == 2) return box(turn(p, 0.7853982), float2(0.64), 0.27);
    float d = length(p) - 0.60;
    for (int i = 0; i < 8; i++) {
        float a = i * 0.7853982 + 0.3926991;
        d = join(d, length(p - 0.55 * float2(sin(a), cos(a))) - 0.265, 0.14);
    }
    return d;
}

static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }

static float eye(float2 p, float2 size, float side, constant U &u) {
    float2 r = 0.195 * size, along = float2(cos(0.56), sin(0.56)), across = float2(-along.y, along.x);
    float pitch = 0.058, thick = min(0.037, r.y * 0.6 + 0.012), row = round(dot(p, across) / pitch), open = 9;
    float drawing = floor(u.time * 4.5);
    for (float k = row - 2; k <= row + 2; k++) {
        float2 at = across * k * pitch, d = along / r, o = at / r;
        float a = dot(d, d), b = dot(d, o), c = dot(o, o) - 1, inside = b * b - a * c;
        if (inside <= 0) continue;
        float reach = sqrt(inside) / a, middle = -b / a;
        float2 shake = float2(hash(float2(k + 31 * side, drawing)), hash(float2(k * 1.7 + 5, drawing + 9 * side))) - 0.5;
        float from = middle - reach * (0.92 + 0.48 * shake.x), to = middle + reach * (0.92 + 0.48 * shake.y);
        float along_ = clamp(dot(p, along), min(from, to), max(from, to));
        open = min(open, length(p - at - along * along_) - thick);
    }
    if (r.y < 0.07) open = min(open, length(float2(p.x - clamp(p.x, -r.x, r.x), p.y)) - 0.026);
    float toNose = side < 0.5 ? p.x : -p.x, lean = u.brow * 0.55;
    open = max(open, (p.y - r.y * (1.25 - 0.95 * abs(u.brow)) + toNose * lean) / sqrt(1 + lean * lean));
    float2 h = float2(abs(p.x), p.y + 0.19) / 0.36;
    float love = h.y + h.x > 1 ? length(h - float2(0.25, 0.75)) - 0.3535534 : sqrt(min(dot(h - float2(0, 1), h - float2(0, 1)), dot(h - 0.5 * max(h.x + h.y, 0.0), h - 0.5 * max(h.x + h.y, 0.0)))) * sign(h.x - h.y);
    open = mix(open, love * 0.36, u.heart);
    float R = 0.165;
    float2 end = float2(sin(0.95), cos(0.95)) * R, q = float2(abs(p.x), (u.curve > 0 ? p.y : -p.y) + R - 0.035);
    float line = (end.y * q.x > end.x * q.y ? length(q - end) : abs(length(q) - R)) - 0.034;
    return mix(open, line, u.shut);
}

fragment float4 orb_fragment(V in [[stage_in]], constant U &u [[buffer(0)]]) {
    float2 p = in.uv;
    float aa = fwidth(p.x) * 0.75;
    int shape = int(u.shape + 0.5);
    p.y += 0.82;
    p = turn(p, u.tilt * 0.6);
    p = float2(p.x * (1 + u.squash * 0.7), p.y / (1 - u.squash));
    p.y -= 0.82;

    float d = body(p, shape);
    float inside = 1 - smoothstep(-aa, aa, d);
    float3 c = u.color.rgb * mix(0.95, 1.04, smoothstep(-0.85, 0.75, p.y));
    c = mix(c, u.color.rgb * 0.86, smoothstep(-0.16, 0.0, d) * smoothstep(0.1, -0.8, p.y) * 0.55);
    c = mix(c, float3(1), smoothstep(-0.13, 0.0, d) * smoothstep(0.1, 0.8, p.y) * 0.22);

    float2 middle = float2(0, shape == 1 ? -0.12 : 0.02) + u.look * float2(0.8, 1), gap = float2(0.285, 0);
    float2 f = turn(p - middle, u.tilt * 0.5);
    float eyes = min(eye(f + gap, u.left, 0, u), eye(f - gap, u.right, 1, u));
    bool dark = dot(u.color.rgb, float3(0.3, 0.6, 0.1)) < 0.3;
    if (dark) c += 0.20 * smoothstep(-aa * 3.5, -aa, d) * mix(0.45, 1.0, smoothstep(-0.8, 0.8, p.y));
    c = mix(c, dark ? float3(0.965, 0.955, 0.94) : float3(0.06, 0.05, 0.06), 1 - smoothstep(-aa, aa, eyes));
    return float4(saturate(c) * inside, inside);
}
"""
}
