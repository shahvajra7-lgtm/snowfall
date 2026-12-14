using System;
using System.Windows;
using System.Windows.Media;
using SnowfallCore;

namespace SnowfallApp;

public partial class TrayPopupWindow : Window
{
    private readonly SnowfallAppController _controller;
    private bool _syncing;

    public TrayPopupWindow(SnowfallAppController controller)
    {
        _controller = controller;
        InitializeComponent();
        Deactivated += (_, _) => Hide();
        SyncFromController();
    }

    public void SyncFromController()
    {
        _syncing = true;
        try
        {
            var cfg = _controller.Config;
            RunningToggle.IsChecked = cfg.IsRunning;

            SliderIntensity.Value = cfg.Intensity;
            SliderFlakeSize.Value = cfg.FlakeSize;
            SliderFallSpeed.Value = cfg.FallSpeed;
            SliderWind.Value = cfg.WindStrength;
            SliderDriftDepth.Value = cfg.MaxAccumulationHeight;

            ChkWindows.IsChecked = cfg.AccumulateOnWindows;
            ChkTaskbar.IsChecked = cfg.AccumulateOnTaskbar;
            ChkIcicles.IsChecked = cfg.IciclesEnabled;
            ChkSnowmen.IsChecked = cfg.SnowmenEnabled;
            ChkCursor.IsChecked = cfg.CursorInteractionEnabled;
            ChkMultiMonitor.IsChecked = cfg.MultiMonitorEnabled;
            ChkFullscreen.IsChecked = cfg.PauseOnFullscreen;
            ChkBattery.IsChecked = cfg.BatterySaverEnabled;
            ChkStartup.IsChecked = _controller.IsLaunchAtStartupEnabled();

            BtnRollSnowman.IsEnabled = cfg.IsRunning && cfg.SnowmenEnabled;

            UpdatePresetHighlights(cfg.Preset);
            UpdateNumericLabels(cfg);
            UpdateStats();
        }
        finally
        {
            _syncing = false;
        }
    }

    public void UpdateStats()
    {
        var cfg = _controller.Config;
        if (!cfg.IsRunning) StatusText.Text = "Paused";
        else if (_controller.IsPausedForFullscreen) StatusText.Text = "Paused (Fullscreen app)";
        else StatusText.Text = $"{cfg.Preset.DisplayName()} • {_controller.ActiveFlakeCount} flakes";

        FooterStatsText.Text = $"Skia 2D • {_controller.ActiveIcicleCount} icicles • {_controller.ActiveSnowmanCount} snowmen";
    }

    public void ShowNearTray()
    {
        SyncFromController();
        UpdateLayout();
        var primary = System.Windows.Forms.Screen.PrimaryScreen;
        if (primary != null)
        {
            float dpi = Win32Interop.GetMonitorDpiScale(primary);
            var wa = primary.WorkingArea;
            double waRight = wa.Right / dpi;
            double waBottom = wa.Bottom / dpi;
            Left = Math.Max(wa.Left / dpi + 8, waRight - ActualWidth - 10);
            Top = Math.Max(wa.Top / dpi + 8, waBottom - ActualHeight - 10);
        }
        Show();
        Activate();
    }

    private void UpdatePresetHighlights(SnowPreset preset)
    {
        var activeBg = new SolidColorBrush(System.Windows.Media.Color.FromArgb(80, 56, 189, 248));
        var activeBorder = new SolidColorBrush(System.Windows.Media.Color.FromArgb(200, 56, 189, 248));
        var normalBg = new SolidColorBrush(System.Windows.Media.Color.FromArgb(24, 255, 255, 255));
        var normalBorder = new SolidColorBrush(System.Windows.Media.Color.FromArgb(40, 255, 255, 255));

        BtnFlurry.Background = preset == SnowPreset.LightFlurry ? activeBg : normalBg;
        BtnFlurry.BorderBrush = preset == SnowPreset.LightFlurry ? activeBorder : normalBorder;

        BtnCozy.Background = preset == SnowPreset.CozyWinter ? activeBg : normalBg;
        BtnCozy.BorderBrush = preset == SnowPreset.CozyWinter ? activeBorder : normalBorder;

        BtnBlizzard.Background = preset == SnowPreset.Blizzard ? activeBg : normalBg;
        BtnBlizzard.BorderBrush = preset == SnowPreset.Blizzard ? activeBorder : normalBorder;
    }

    private void UpdateNumericLabels(SnowfallConfig cfg)
    {
        TxtIntensity.Text = $"{(int)MathF.Round(cfg.Intensity * 100f)}%";
        TxtFlakeSize.Text = $"{cfg.FlakeSize:0.0}x";
        TxtFallSpeed.Text = $"{cfg.FallSpeed:0.0}x";
        TxtWind.Text = MathF.Abs(cfg.WindStrength) < 0.05f
            ? "Calm"
            : (cfg.WindStrength < 0f ? $"← {(int)MathF.Round(-cfg.WindStrength * 100f)}%" : $"{(int)MathF.Round(cfg.WindStrength * 100f)}% →");
        TxtDriftDepth.Text = $"{(int)MathF.Round(cfg.MaxAccumulationHeight)} px";
    }

    private void OnRunningChanged(object sender, RoutedEventArgs e)
    {
        if (_syncing) return;
        _controller.Config.IsRunning = RunningToggle.IsChecked == true;
        _controller.NotifyConfigChanged();
        SyncFromController();
    }

    private void OnPresetFlurry(object sender, RoutedEventArgs e) => ApplyPreset(SnowPreset.LightFlurry);
    private void OnPresetCozy(object sender, RoutedEventArgs e) => ApplyPreset(SnowPreset.CozyWinter);
    private void OnPresetBlizzard(object sender, RoutedEventArgs e) => ApplyPreset(SnowPreset.Blizzard);

    private void ApplyPreset(SnowPreset preset)
    {
        _controller.Config.ApplyPreset(preset);
        _controller.NotifyConfigChanged();
        SyncFromController();
    }

    private void OnSpawnSnowmanClick(object sender, RoutedEventArgs e) => _controller.SpawnSnowman();
    private void OnClearSnowClick(object sender, RoutedEventArgs e) => _controller.TriggerSnowplowClear();

    private void OnSliderChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (_syncing || !IsLoaded) return;
        var cfg = _controller.Config;
        cfg.Intensity = (float)SliderIntensity.Value;
        cfg.FlakeSize = (float)SliderFlakeSize.Value;
        cfg.FallSpeed = (float)SliderFallSpeed.Value;
        cfg.WindStrength = (float)SliderWind.Value;
        cfg.MaxAccumulationHeight = (float)SliderDriftDepth.Value;
        cfg.Preset = SnowPreset.Custom;
        _controller.NotifyConfigChanged();
        UpdatePresetHighlights(cfg.Preset);
        UpdateNumericLabels(cfg);
    }

    private void OnToggleChanged(object sender, RoutedEventArgs e)
    {
        if (_syncing || !IsLoaded) return;
        var cfg = _controller.Config;
        cfg.AccumulateOnWindows = ChkWindows.IsChecked == true;
        cfg.AccumulateOnTaskbar = ChkTaskbar.IsChecked == true;
        cfg.IciclesEnabled = ChkIcicles.IsChecked == true;
        cfg.SnowmenEnabled = ChkSnowmen.IsChecked == true;
        cfg.CursorInteractionEnabled = ChkCursor.IsChecked == true;
        cfg.MultiMonitorEnabled = ChkMultiMonitor.IsChecked == true;
        cfg.PauseOnFullscreen = ChkFullscreen.IsChecked == true;
        cfg.BatterySaverEnabled = ChkBattery.IsChecked == true;
        _controller.NotifyConfigChanged();
        BtnRollSnowman.IsEnabled = cfg.IsRunning && cfg.SnowmenEnabled;
    }

    private void OnStartupChanged(object sender, RoutedEventArgs e)
    {
        if (_syncing || !IsLoaded) return;
        _controller.SetLaunchAtStartup(ChkStartup.IsChecked == true);
    }

    private void OnQuitClick(object sender, RoutedEventArgs e) => _controller.Quit();
}
