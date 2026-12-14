using System;
using System.Collections.Generic;

namespace SnowfallCore;

public enum SnowflakeKind : byte
{
    SoftBokeh = 0,
    Crystal = 1,
    Clump = 2,
    IceShard = 3
}

public struct SnowParticle
{
    public float X;
    public float Y;
    public float PrevY;
    public float VX;
    public float VY;
    public float Size;
    public float Depth;
    public float Rotation;
    public float AngularVelocity;
    public float FlutterPhase;
    public float FlutterFreq;
    public float Alpha;
    public SnowflakeKind Kind;
    public bool IsAmbient;
    public bool CanAccumulate;
    public float Age;
    public float MaxLife;
}

public struct FastRng
{
    private ulong _state;

    public FastRng(ulong seed = 0x5EED_F00D_CAFE_BEEFUL)
    {
        _state = seed == 0 ? 0x9E37_79B9_7F4A_7C15UL : seed;
    }

    public ulong NextUInt64()
    {
        _state ^= _state >> 12;
        _state ^= _state << 25;
        _state ^= _state >> 27;
        return _state * 0x2545_F491_4F6C_DD1DUL;
    }

    public float NextFloat()
    {
        ulong v = NextUInt64() >> 40;
        return v / (float)(1 << 24);
    }

    public float Range(float low, float high) => low + (high - low) * NextFloat();
}

public sealed class ParticleSystem
{
    public List<SnowParticle> Particles { get; } = new(3200);
    private FastRng _rng = new(0x2026_1225_A1B2_C3D4UL);
    private const int MaxBurstParticles = 1800;

    public int AmbientCount
    {
        get
        {
            int count = 0;
            for (int i = 0; i < Particles.Count; i++)
            {
                if (Particles[i].IsAmbient) count++;
            }
            return count;
        }
    }

    public void Clear() => Particles.Clear();

    public void ClearAmbient() => Particles.RemoveAll(p => p.IsAmbient);

    public void Prewarm(SimPoint screenSize, SnowfallConfig config, float powerScale = 1.0f)
    {
        int target = config.TargetFlakeCount(screenSize.X * screenSize.Y, powerScale);
        Particles.Clear();
        for (int i = 0; i < target; i++)
        {
            float y = _rng.Range(-12f, screenSize.Y);
            Particles.Add(MakeAmbientFlake(screenSize.X, y, config));
        }
    }

    public void MaintainAmbientPopulation(SimPoint screenSize, SnowfallConfig config, float dt, float powerScale = 1.0f)
    {
        int target = config.TargetFlakeCount(screenSize.X * screenSize.Y, powerScale);
        int currentAmbient = AmbientCount;
        if (currentAmbient < target)
        {
            int deficit = target - currentAmbient;
            int maxPerFrame = Math.Max(2, (int)(target * dt * 1.4f));
            int toSpawn = Math.Min(deficit, maxPerFrame);
            for (int i = 0; i < toSpawn; i++)
            {
                float spawnY = _rng.Range(-18f, -2f);
                Particles.Add(MakeAmbientFlake(screenSize.X, spawnY, config));
            }
        }
        else if (currentAmbient > target + 40)
        {
            int limit = Math.Min(30, currentAmbient - target);
            int removed = 0;
            for (int i = Particles.Count - 1; i >= 0 && removed < limit; i--)
            {
                if (Particles[i].IsAmbient && Particles[i].Y < 10f)
                {
                    int last = Particles.Count - 1;
                    Particles[i] = Particles[last];
                    Particles.RemoveAt(last);
                    removed++;
                }
            }
        }
    }

    public SnowParticle MakeAmbientFlake(float screenWidth, float y, SnowfallConfig config)
    {
        float depth = _rng.Range(0.22f, 1.0f);
        bool isCrystal = depth > 0.62f && _rng.NextFloat() < 0.28f;
        float baseRadius = isCrystal ? _rng.Range(2.6f, 5.2f) : _rng.Range(1.4f, 3.6f);
        float size = baseRadius * (0.45f + 0.72f * depth) * config.FlakeSize;
        float fallVel = (26.0f + 48.0f * depth) * config.FallSpeed * _rng.Range(0.85f, 1.15f);
        float alpha = (0.32f + 0.63f * depth) * _rng.Range(0.85f, 1.0f);

        return new SnowParticle
        {
            X = _rng.Range(-20f, screenWidth + 20f),
            Y = y,
            PrevY = y,
            VX = _rng.Range(-8f, 8f),
            VY = fallVel,
            Size = size,
            Depth = depth,
            Rotation = _rng.Range(0f, MathF.PI * 2f),
            AngularVelocity = _rng.Range(-1.4f, 1.4f),
            FlutterPhase = _rng.Range(0f, MathF.PI * 2f),
            FlutterFreq = _rng.Range(1.1f, 2.8f),
            Alpha = alpha,
            Kind = isCrystal ? SnowflakeKind.Crystal : SnowflakeKind.SoftBokeh,
            IsAmbient = true,
            CanAccumulate = depth > 0.34f,
            Age = 0f,
            MaxLife = 999f
        };
    }

    public void SpawnSnowBurst(
        float x, float y, float vx, float vy, int count,
        float spreadX = 26f, float spreadY = 18f,
        float minSize = 2.0f, float maxSize = 4.8f,
        SnowflakeKind kind = SnowflakeKind.Clump,
        bool canAccumulate = false)
    {
        int currentBurst = Particles.Count - AmbientCount;
        int available = Math.Max(0, MaxBurstParticles - currentBurst);
        int actualCount = Math.Min(count, available);
        if (actualCount <= 0) return;

        for (int i = 0; i < actualCount; i++)
        {
            float pvx = vx + _rng.Range(-spreadX, spreadX);
            float pvy = vy + _rng.Range(-spreadY, spreadY * 0.5f);
            float size = _rng.Range(minSize, maxSize);
            float life = kind == SnowflakeKind.IceShard ? _rng.Range(1.2f, 2.4f) : _rng.Range(1.8f, 4.2f);
            float py = y + _rng.Range(-3f, 2f);
            Particles.Add(new SnowParticle
            {
                X = x + _rng.Range(-4f, 4f),
                Y = py,
                PrevY = py,
                VX = pvx,
                VY = pvy,
                Size = size,
                Depth = _rng.Range(0.65f, 1.0f),
                Rotation = _rng.Range(0f, MathF.PI * 2f),
                AngularVelocity = _rng.Range(-5.0f, 5.0f),
                FlutterPhase = _rng.Range(0f, MathF.PI * 2f),
                FlutterFreq = _rng.Range(2.0f, 4.0f),
                Alpha = kind == SnowflakeKind.IceShard ? 0.92f : _rng.Range(0.75f, 0.98f),
                Kind = kind,
                IsAmbient = false,
                CanAccumulate = canAccumulate,
                Age = 0f,
                MaxLife = life
            });
        }
    }

    public void Step(float dt, float time, SimPoint screenSize, SnowfallConfig config, SimPoint? cursorPos, SimPoint cursorVel)
    {
        float clampedDt = MathF.Min(dt, 0.05f);
        float gust = config.WindGustsEnabled
            ? (MathF.Sin(time * 0.42f) * 0.45f + MathF.Sin(time * 1.13f + 1.7f) * 0.22f) * 38.0f
            : 0.0f;
        float baseWind = config.WindStrength * 125.0f + gust;

        float cursorSpeed = MathF.Sqrt(cursorVel.X * cursorVel.X + cursorVel.Y * cursorVel.Y);
        const float cursorRadius = 54.0f;

        int idx = 0;
        while (idx < Particles.Count)
        {
            var p = Particles[idx];
            p.PrevY = p.Y;
            p.Age += clampedDt;

            if (p.IsAmbient)
            {
                float flutter = MathF.Sin(time * p.FlutterFreq + p.FlutterPhase) * (16.0f + 18.0f * (1.0f - p.Depth));
                float targetVX = baseWind * (0.45f + 0.65f * p.Depth) + flutter;
                float targetVY = (28.0f + 48.0f * p.Depth) * config.FallSpeed;

                p.VX += (targetVX - p.VX) * MathF.Min(1.0f, clampedDt * 2.8f);
                p.VY += (targetVY - p.VY) * MathF.Min(1.0f, clampedDt * 2.4f);
            }
            else
            {
                float gravity = p.Kind == SnowflakeKind.IceShard ? 390.0f : 210.0f;
                p.VY += gravity * clampedDt;
                p.VX += (baseWind * 0.35f - p.VX) * MathF.Min(1.0f, clampedDt * 1.1f);
                p.VY = MathF.Min(p.VY, p.Kind == SnowflakeKind.IceShard ? 540.0f : 310.0f);
            }

            if (config.CursorInteractionEnabled && cursorPos.HasValue)
            {
                var c = cursorPos.Value;
                float dx = p.X - c.X;
                float dy = p.Y - c.Y;
                float distSq = dx * dx + dy * dy;
                if (distSq < cursorRadius * cursorRadius && distSq > 0.01f)
                {
                    float dist = MathF.Sqrt(distSq);
                    float falloff = 1.0f - dist / cursorRadius;
                    float nx = dx / dist;
                    float ny = dy / dist;
                    float impulse = (95.0f + MathF.Min(cursorSpeed * 0.38f, 260.0f)) * falloff * clampedDt * 4.5f;
                    p.VX += nx * impulse + cursorVel.X * 0.14f * falloff;
                    p.VY += ny * impulse + cursorVel.Y * 0.09f * falloff - 18.0f * falloff;
                }
            }

            p.X += p.VX * clampedDt;
            p.Y += p.VY * clampedDt;
            p.Rotation += p.AngularVelocity * clampedDt;

            if (p.IsAmbient)
            {
                if (p.X < -30f) p.X = screenSize.X + 25f;
                else if (p.X > screenSize.X + 30f) p.X = -25f;
            }

            bool expired = !p.IsAmbient && (p.Age >= p.MaxLife || p.Y > screenSize.Y + 30f);
            if (expired)
            {
                int last = Particles.Count - 1;
                Particles[idx] = Particles[last];
                Particles.RemoveAt(last);
                continue;
            }

            if (p.IsAmbient && p.Y > screenSize.Y + 18f)
            {
                p = MakeAmbientFlake(screenSize.X, _rng.Range(-18f, -2f), config);
            }

            if (!p.IsAmbient && p.Age > p.MaxLife * 0.72f)
            {
                float fade = 1.0f - (p.Age - p.MaxLife * 0.72f) / (p.MaxLife * 0.28f);
                p.Alpha = MathF.Max(0f, p.Alpha * MathF.Max(0.85f, fade));
            }

            Particles[idx] = p;
            idx++;
        }
    }

    public void RecycleOrRemove(int index, float screenWidth, SnowfallConfig config)
    {
        if (index < 0 || index >= Particles.Count) return;
        if (Particles[index].IsAmbient)
        {
            Particles[index] = MakeAmbientFlake(screenWidth, _rng.Range(-18f, -2f), config);
        }
        else
        {
            int last = Particles.Count - 1;
            Particles[index] = Particles[last];
            Particles.RemoveAt(last);
        }
    }
}
