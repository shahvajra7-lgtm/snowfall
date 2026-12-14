using System;
using System.Threading;
using System.Windows;

namespace SnowfallApp;

public partial class App : System.Windows.Application
{
    private Mutex? _singleInstanceMutex;
    private SnowfallAppController? _controller;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        _singleInstanceMutex = new Mutex(true, "SnowfallWindowsSingleInstanceMutex", out bool createdNew);
        if (!createdNew)
        {
            Shutdown();
            return;
        }
        _controller = new SnowfallAppController();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _controller?.Dispose();
        _singleInstanceMutex?.Dispose();
        base.OnExit(e);
    }
}
