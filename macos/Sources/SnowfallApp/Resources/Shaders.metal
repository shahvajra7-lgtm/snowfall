#include <metal_stdlib>
using namespace metal;

struct FrameUniforms {
    float2 screenSize;
    float time;
    float pad;
};

inline float2 toNDC(float2 pos, float2 screenSize) {
    float2 ndc;
    ndc.x = (pos.x / max(1.0f, screenSize.x)) * 2.0f - 1.0f;
    ndc.y = 1.0f - (pos.y / max(1.0f, screenSize.y)) * 2.0f;
    return ndc;
}

inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

// ============================================================================
// 1. VOLUMETRIC 3D-SHADED SNOW DRIFTS
// ============================================================================

struct DriftVertexIn {
    float2 position;
    float2 normal;
    float heightNorm;
    float worldX;
    float alpha;
    float pad;
};

struct DriftVarying {
    float4 position [[position]];
    float2 normal;
    float heightNorm;
    float worldX;
    float alpha;
};

vertex DriftVarying drift_vertex(
    uint vid [[vertex_id]],
    device const DriftVertexIn* vertices [[buffer(0)]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    DriftVertexIn v = vertices[vid];
    DriftVarying out;
    out.position = float4(toNDC(v.position, u.screenSize), 0.0f, 1.0f);
    out.normal = v.normal;
    out.heightNorm = v.heightNorm;
    out.worldX = v.worldX;
    out.alpha = v.alpha;
    return out;
}

fragment float4 drift_fragment(
    DriftVarying in [[stage_in]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    float2 n = normalize(in.normal + float2(0.0f, -0.001f));
    float2 lightDir = normalize(float2(-0.42f, -0.90f)); // Top-left winter sky light (Y-down)
    float ndotl = clamp(dot(n, lightDir) * 0.5f + 0.5f, 0.0f, 1.0f);

    float3 shadowCol = float3(0.75f, 0.87f, 0.98f);
    float3 midCol    = float3(0.92f, 0.96f, 1.00f);
    float3 crestCol  = float3(0.99f, 0.995f, 1.00f);

    float h = clamp(in.heightNorm, 0.0f, 1.0f);
    float3 col = mix(shadowCol, midCol, smoothstep(0.0f, 0.55f, h));
    col = mix(col, crestCol, smoothstep(0.45f, 0.98f, h) * (0.65f + 0.35f * ndotl));

    // Subtle soft underside ambient shadow at window contact line
    float contactShade = mix(0.86f, 1.0f, smoothstep(0.0f, 0.22f, h));
    col *= contactShade;

    // Gentle snow crystalline sparkle
    float2 cell = floor(float2(in.worldX * 0.35f, h * 10.0f));
    float rnd = hash12(cell);
    float twinkle = pow(max(0.0f, sin(u.time * (1.8f + rnd * 2.5f) + rnd * 25.0f)), 16.0f);
    col += float3(0.18f, 0.22f, 0.28f) * twinkle * smoothstep(0.35f, 0.9f, h);

    float a = clamp(in.alpha, 0.0f, 1.0f);
    return float4(col * a, a);
}

// ============================================================================
// 2. TRANSLUCENT GLACIAL ICICLES
// ============================================================================

struct IcicleVertexIn {
    float2 position;
    float2 uv;
    float seed;
    float alpha;
};

struct IcicleVarying {
    float4 position [[position]];
    float2 uv;
    float seed;
    float alpha;
};

vertex IcicleVarying icicle_vertex(
    uint vid [[vertex_id]],
    device const IcicleVertexIn* vertices [[buffer(0)]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    IcicleVertexIn v = vertices[vid];
    IcicleVarying out;
    out.position = float4(toNDC(v.position, u.screenSize), 0.0f, 1.0f);
    out.uv = v.uv;
    out.seed = v.seed;
    out.alpha = v.alpha;
    return out;
}

fragment float4 icicle_fragment(
    IcicleVarying in [[stage_in]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    float edgeDist = abs(in.uv.x);
    float edgeAA = 1.0f - smoothstep(0.75f, 1.0f, edgeDist);

    // Subtle horizontal ribbing along icicle length
    float ridge = 0.5f + 0.5f * sin(in.uv.y * 16.0f + in.seed);

    // Bright icy specular streak on left side
    float dxSpec = (in.uv.x + 0.30f) * 3.8f;
    float spec = exp(-(dxSpec * dxSpec)) * (0.72f + 0.28f * ridge);
    float rim = smoothstep(0.45f, 0.92f, edgeDist) * 0.45f;

    float3 iceBody = mix(float3(0.72f, 0.90f, 1.0f), float3(0.95f, 0.99f, 1.0f), 1.0f - in.uv.y * 0.35f);
    float3 col = iceBody + float3(0.28f, 0.34f, 0.40f) * (spec + rim);

    // Gentle glint
    float glint = pow(max(0.0f, sin(u.time * 1.4f + in.seed + in.uv.y * 3.0f)), 24.0f) * 0.25f;
    col += float3(glint);

    float tipFade = 1.0f - smoothstep(0.84f, 1.0f, in.uv.y) * 0.35f;
    float a = clamp(in.alpha * edgeAA * tipFade * (0.64f + 0.28f * spec + 0.14f * rim), 0.0f, 0.96f);
    return float4(col * a, a);
}

// ============================================================================
// 3. FALLING SNOWFLAKES, CRYSTALS, CLUMPS & ICE SHARDS
// ============================================================================

struct FlakeInstanceIn {
    float2 position;
    float size;
    float depth;
    float rotation;
    float kind;
    float alpha;
    float pad;
};

struct FlakeVarying {
    float4 position [[position]];
    float2 localUV;
    float depth;
    float kind;
    float alpha;
};

constant float2 kQuadCorners[6] = {
    float2(-1.0f, -1.0f),
    float2( 1.0f, -1.0f),
    float2( 1.0f,  1.0f),
    float2(-1.0f, -1.0f),
    float2( 1.0f,  1.0f),
    float2(-1.0f,  1.0f)
};

vertex FlakeVarying flake_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const FlakeInstanceIn* instances [[buffer(0)]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    FlakeInstanceIn inst = instances[iid];
    float2 corner = kQuadCorners[vid % 6];

    float c = cos(inst.rotation);
    float s = sin(inst.rotation);
    float2 rotated = float2(
        corner.x * c - corner.y * s,
        corner.x * s + corner.y * c
    );

    float extent = inst.size * 1.55f;
    float2 worldPos = inst.position + rotated * extent;

    FlakeVarying out;
    out.position = float4(toNDC(worldPos, u.screenSize), 0.0f, 1.0f);
    out.localUV = corner; // in [-1, 1] rotated crystal space
    out.depth = inst.depth;
    out.kind = inst.kind;
    out.alpha = inst.alpha;
    return out;
}

fragment float4 flake_fragment(FlakeVarying in [[stage_in]]) {
    float2 p = in.localUV;
    float r = length(p);
    if (r > 1.0f) {
        discard_fragment();
    }

    float3 col = float3(0.96f, 0.985f, 1.0f);
    float mask = 0.0f;

    if (in.kind < 0.5f) {
        // Soft atmospheric bokeh snowflake with subtle depth-based edge softness
        float edge = mix(0.25f, 0.55f, in.depth);
        mask = 1.0f - smoothstep(edge, 0.98f, r);
        float coreHighlight = 1.0f - smoothstep(0.0f, 0.5f, length(p - float2(-0.18f, -0.18f)));
        col = mix(float3(0.86f, 0.94f, 1.0f), float3(1.0f), coreHighlight * 0.7f + in.depth * 0.3f);
    } else if (in.kind < 1.5f) {
        // 6-fold symmetric crystalline snowflake
        float angle = atan2(p.y, p.x) + M_PI_F;
        float sector = M_PI_F / 3.0f;
        float folded = abs(fract(angle / sector) - 0.5f) * sector;
        float2 sp = float2(cos(folded), sin(folded)) * r;

        // Main radial spoke
        float spoke = 1.0f - smoothstep(0.055f, 0.125f, abs(sp.y));
        spoke *= 1.0f - smoothstep(0.76f, 0.95f, sp.x);

        // Two chevron branches along spoke
        float b1 = abs((sp.x - 0.32f) * 0.75f - sp.y);
        float branch1 = (1.0f - smoothstep(0.045f, 0.11f, b1)) * step(0.30f, sp.x) * (1.0f - smoothstep(0.56f, 0.68f, sp.x));

        float b2 = abs((sp.x - 0.56f) * 0.85f - sp.y);
        float branch2 = (1.0f - smoothstep(0.04f, 0.095f, b2)) * step(0.54f, sp.x) * (1.0f - smoothstep(0.74f, 0.86f, sp.x));

        float hub = 1.0f - smoothstep(0.14f, 0.24f, r);
        mask = max(hub, max(spoke, max(branch1, branch2)));
        col = float3(0.95f, 0.985f, 1.0f);
    } else if (in.kind < 2.5f) {
        // Tumbling snow clump
        float bump = 0.88f + 0.12f * sin(atan2(p.y, p.x) * 5.0f);
        mask = 1.0f - smoothstep(0.45f * bump, 0.96f * bump, r);
        float shade = clamp(0.65f + 0.35f * (-p.x * 0.5f - p.y * 0.7f), 0.35f, 1.0f);
        col = mix(float3(0.78f, 0.88f, 0.98f), float3(1.0f), shade);
    } else {
        // Faceted ice shard
        float diamond = abs(p.x) * 1.9f + abs(p.y) * 0.78f;
        mask = 1.0f - smoothstep(0.72f, 0.98f, diamond);
        float spec = 1.0f - smoothstep(0.0f, 0.45f, abs(p.x + 0.18f));
        col = mix(float3(0.72f, 0.92f, 1.0f), float3(1.0f), spec * 0.75f);
    }

    float a = clamp(mask * in.alpha, 0.0f, 1.0f);
    return float4(col * a, a);
}

// ============================================================================
// 4. 3D-SHADED SNOWMAN & SNOWBALL PRIMITIVES
// ============================================================================

struct SnowShapeInstanceIn {
    float2 center;
    float2 halfSize;
    float rotation;
    float shapeType;
    float2 extra;
    float4 color;
};

struct ShapeVarying {
    float4 position [[position]];
    float2 localUV;   // in [-1, 1] inside shape bounding quad
    float2 halfSize;
    float shapeType;
    float rollAngle;
    float alpha;
    float4 color;
};

vertex ShapeVarying shape_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const SnowShapeInstanceIn* instances [[buffer(0)]],
    constant FrameUniforms& u [[buffer(1)]]
) {
    SnowShapeInstanceIn inst = instances[iid];
    float2 corner = kQuadCorners[vid % 6];

    // Add 1.5pt padding around bounds for clean anti-aliasing
    float2 paddedHalf = inst.halfSize + float2(1.5f);
    float2 scaled = corner * paddedHalf;

    float c = cos(inst.rotation);
    float s = sin(inst.rotation);
    float2 rotated = float2(
        scaled.x * c - scaled.y * s,
        scaled.x * s + scaled.y * c
    );

    float2 worldPos = inst.center + rotated;
    ShapeVarying out;
    out.position = float4(toNDC(worldPos, u.screenSize), 0.0f, 1.0f);
    out.localUV = scaled / max(float2(0.001f), inst.halfSize);
    out.halfSize = inst.halfSize;
    out.shapeType = inst.shapeType;
    out.rollAngle = inst.extra.x;
    out.alpha = inst.extra.y;
    out.color = inst.color;
    return out;
}

inline float sdCapsule2D(float2 p, float halfLen, float thickness) {
    float2 q = float2(max(0.0f, abs(p.x) - max(0.0f, halfLen - thickness)), p.y);
    return length(q) - thickness;
}

fragment float4 shape_fragment(ShapeVarying in [[stage_in]]) {
    float2 uv = in.localUV;
    float aa = 1.5f / max(1.0f, min(in.halfSize.x, in.halfSize.y));

    if (in.shapeType < 0.5f) {
        // 3D-lit snow sphere
        float r2 = dot(uv, uv);
        float r = sqrt(r2);
        float mask = 1.0f - smoothstep(1.0f - aa, 1.0f + aa * 0.5f, r);
        if (mask <= 0.001f) discard_fragment();

        float nz = sqrt(max(0.0f, 1.0f - min(1.0f, r2)));
        float3 n3 = normalize(float3(uv.x, -uv.y, nz));
        float3 light3 = normalize(float3(-0.45f, 0.55f, 0.70f));
        float diff = clamp(dot(n3, light3) * 0.5f + 0.5f, 0.0f, 1.0f);

        // Subtle rolling snow texture
        float grain = sin((uv.x * cos(in.rollAngle) - uv.y * sin(in.rollAngle)) * 7.0f) * 0.025f;

        float3 shadow = float3(0.72f, 0.85f, 0.97f);
        float3 lit    = in.color.rgb;
        float3 col = mix(shadow, lit, smoothstep(0.15f, 0.95f, diff + grain));
        // Soft specular rim
        col += float3(0.08f, 0.10f, 0.12f) * pow(diff, 6.0f);

        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    } else if (in.shapeType < 1.5f) {
        // Carrot nose cone pointing +X in local space: x in [-1, 1], |y| <= 0.5 * (1 - x)
        float halfW = clamp((1.0f - uv.x) * 0.5f, 0.0f, 1.0f);
        float inX = step(-1.0f, uv.x) * (1.0f - smoothstep(0.88f, 1.05f, uv.x));
        float inY = 1.0f - smoothstep(max(0.02f, halfW - aa), max(0.05f, halfW + aa), abs(uv.y));
        float mask = inX * inY;
        if (mask <= 0.001f) discard_fragment();

        float shade = clamp(0.72f - uv.y * 0.35f, 0.45f, 1.0f);
        float3 col = in.color.rgb * shade;
        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    } else if (in.shapeType < 2.5f) {
        // Glossy coal eye/button
        float r = length(uv);
        float mask = 1.0f - smoothstep(1.0f - aa, 1.0f + aa, r);
        if (mask <= 0.001f) discard_fragment();
        float catchlight = 1.0f - smoothstep(0.0f, 0.42f, length(uv - float2(-0.32f, -0.32f)));
        float3 col = mix(in.color.rgb, float3(0.65f, 0.72f, 0.80f), catchlight * 0.55f);
        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    } else if (in.shapeType < 4.5f) {
        // Scarf or twig arm rounded capsule in pixel coordinates
        float2 px = uv * in.halfSize;
        float thick = min(in.halfSize.x, in.halfSize.y);
        float len = max(in.halfSize.x, in.halfSize.y);
        float2 axisP = (in.halfSize.x >= in.halfSize.y) ? px : px.yx;
        float d = sdCapsule2D(axisP, len, thick);
        float mask = 1.0f - smoothstep(-0.8f, 0.8f, d);
        if (mask <= 0.001f) discard_fragment();

        float shade = clamp(0.82f - uv.y * 0.22f, 0.55f, 1.08f);
        float3 col = in.color.rgb * shade;
        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    } else if (in.shapeType < 5.5f) {
        // Beveled rounded box (snowplow cab, hopper, chassis, glass window)
        float2 px = uv * in.halfSize;
        float r = min(min(in.halfSize.x, in.halfSize.y) * 0.35f, 3.2f);
        float2 q = abs(px) - (in.halfSize - float2(r));
        float d = length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
        float mask = 1.0f - smoothstep(-0.75f, 0.75f, d);
        if (mask <= 0.001f) discard_fragment();

        float3 col = in.color.rgb;
        if (in.rollAngle > 0.5f) {
            float sheen = smoothstep(0.05f, 0.25f, 0.35f - abs(uv.x + uv.y * 0.65f));
            col = mix(col * 0.72f, float3(0.95f, 0.99f, 1.0f), sheen * 0.65f);
        } else {
            float shade = clamp(1.06f - (uv.y + 1.0f) * 0.14f, 0.74f, 1.08f);
            float topRim = smoothstep(-0.45f, -1.0f, uv.y) * 0.10f;
            col = col * shade + float3(topRim);
        }
        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    } else {
        // Curved snowplow blade (rollAngle >= 0 means facing right, < 0 facing left)
        float dir = (in.rollAngle >= 0.0f) ? 1.0f : -1.0f;
        float fx = uv.x * dir;
        float y = uv.y;
        float frontX = 0.28f + 0.58f * (y * y) + 0.12f * y;
        float backX = frontX - 0.52f;

        float dx = max(backX - fx, fx - frontX);
        float dy = abs(y) - 0.96f;
        float aaX = 0.85f / max(1.0f, in.halfSize.x);
        float aaY = 0.85f / max(1.0f, in.halfSize.y);
        float mask = (1.0f - smoothstep(-aaX, aaX, dx)) * (1.0f - smoothstep(-aaY, aaY, dy));
        if (mask <= 0.001f) discard_fragment();

        float3 col = in.color.rgb * clamp(0.88f - y * 0.16f, 0.68f, 1.08f);
        // Metallic specular curve highlight
        float dySpec = (y + 0.35f) * 3.0f;
        float spec = exp(-(dySpec * dySpec)) * 0.22f;
        col += float3(spec);
        // Steel cutting edge along the bottom of the blade
        col = mix(col, float3(0.76f, 0.82f, 0.88f), smoothstep(0.66f, 0.78f, y));
        float a = clamp(mask * in.alpha, 0.0f, 1.0f);
        return float4(col * a, a);
    }
}
