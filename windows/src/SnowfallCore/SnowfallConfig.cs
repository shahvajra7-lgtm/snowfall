using System;
using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnowfallCore;

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum SnowPreset
{
    LightFlurry,
    CozyWinter,
    Blizzard,
    Custom
}

public static class SnowPresetExtensions
{
    public static string DisplayName(this SnowPreset preset) => preset switch
    {
        SnowPreset.LightFlurry => "Light Flurry",
        SnowPreset.CozyWinter => "Cozy Winter",
        SnowPreset.Blizzard => "Blizzard",
        _ => "Custom"
    };

    public static string ShortName(this SnowPreset preset) => preset switch
    {
        SnowPreset.LightFlurry => "Flurry",
        SnowPreset.CozyWinter => "Cozy",
        SnowPreset.Blizzard => "Blizzard",
        _ => "Custom"
    };
}

public sealed class SnowfallConfig
{
    public bool IsRunning { get; set; } = true;
    public SnowPreset Preset { get; set; } = SnowPreset.CozyWinter;

    public float Intensity { get; set; } = 0.55f;
    public float FlakeSize { get; set; } = 1.0f;
    public float FallSpeed { get; set; } = 1.0f;
    public float WindStrength { get; set; } = 0.12f;
    public bool WindGustsEnabled { get; set; } = true;
    public float MaxAccumulationHeight { get; set; } = 18.0f;
    public float AccumulationRate { get; set; } = 1.0f;

    public bool AccumulateOnWindows { get; set; } = true;
    public bool AccumulateOnTaskbar { get; set; } = true;
    public bool IciclesEnabled { get; set; } = true;
    public bool SnowmenEnabled { get; set; } = true;
    public bool CursorInteractionEnabled { get; set; } = true;

    public bool MultiMonitorEnabled { get; set; } = true;
    public bool PauseOnFullscreen { get; set; } = true;
    public bool BatterySaverEnabled { get; set; } = false;

    public SnowfallConfig Clone() => (SnowfallConfig)MemberwiseClone();

    public void ApplyPreset(SnowPreset newPreset)
    {
        Preset = newPreset;
        switch (newPreset)
        {
            case SnowPreset.LightFlurry:
                Intensity = 0.25f;
                FlakeSize = 0.85f;
                FallSpeed = 0.78f;
                WindStrength = 0.06f;
                WindGustsEnabled = true;
                MaxAccumulationHeight = 12.0f;
                AccumulationRate = 0.75f;
                break;
            case SnowPreset.CozyWinter:
                Intensity = 0.55f;
                FlakeSize = 1.0f;
                FallSpeed = 1.0f;
                WindStrength = 0.12f;
                WindGustsEnabled = true;
                MaxAccumulationHeight = 18.0f;
                AccumulationRate = 1.0f;
                break;
            case SnowPreset.Blizzard:
                Intensity = 1.0f;
                FlakeSize = 1.2f;
                FallSpeed = 1.55f;
                WindStrength = 0.65f;
                WindGustsEnabled = true;
                MaxAccumulationHeight = 26.0f;
                AccumulationRate = 1.65f;
                break;
            case SnowPreset.Custom:
                break;
        }
    }

    public int TargetFlakeCount(float screenArea, float effectivePowerScale = 1.0f)
    {
        float areaFactor = Math.Clamp(screenArea / (1728.0f * 1117.0f), 0.5f, 2.2f);
        const float baseMin = 220f;
        const float baseMax = 2800f;
        float clampedIntensity = Math.Clamp(Intensity, 0.05f, 1.0f);
        float count = (baseMin + (baseMax - baseMin) * MathF.Pow(clampedIntensity, 1.25f))
            * areaFactor
            * effectivePowerScale;
        return Math.Max(80, (int)MathF.Round(count));
    }
}

public static class SnowfallConfigStore
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    private static string ConfigPath
    {
        get
        {
            var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            return Path.Combine(appData, "SnowfallWindows", "config.json");
        }
    }

    public static SnowfallConfig Load()
    {
        try
        {
            if (File.Exists(ConfigPath))
            {
                var json = File.ReadAllText(ConfigPath);
                return JsonSerializer.Deserialize<SnowfallConfig>(json, JsonOptions) ?? new SnowfallConfig();
            }
        }
        catch
        {
            // Fall back cleanly to default settings
        }
        return new SnowfallConfig();
    }

    public static void Save(SnowfallConfig config)
    {
        try
        {
            var dir = Path.GetDirectoryName(ConfigPath);
            if (!string.IsNullOrEmpty(dir))
            {
                Directory.CreateDirectory(dir);
            }
            var json = JsonSerializer.Serialize(config, JsonOptions);
            File.WriteAllText(ConfigPath, json);
        }
        catch
        {
            // Ignore transient disk write failures
        }
    }
}
