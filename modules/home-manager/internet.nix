{pkgs, ...}: let
  # Firefox, set to unload unused tabs when memory runs low.
  firefoxWithPolicies = pkgs.firefox.override {
    extraPolicies.Preferences."browser.tabs.unloadOnLowMemory" = {
      Value = true;
      Status = "default";
    };
    # Collect JS garbage sooner: run a GC when the heap reaches 1.2x (not
    # 1.5x, or 3x for small heaps) of what survived the last one. Policies
    # can't set javascript.* prefs, so these go through autoconfig; as
    # defaults they can still be changed in about:config.
    extraPrefs = ''
      defaultPref("javascript.options.mem.gc_low_frequency_heap_growth", 120);
      defaultPref("javascript.options.mem.gc_high_frequency_large_heap_growth", 120);
      defaultPref("javascript.options.mem.gc_high_frequency_small_heap_growth", 150);
    '';
  };

  # Leave half of RAM for the desktop and other workloads. MemoryHigh at 20%
  # can force reclaim even with free RAM. Bound swap separately so
  # Firefox can't push several GiB of active tabs onto disk.
  firefoxLauncher = pkgs.writeShellScriptBin "firefox" ''
    exec ${pkgs.systemd}/bin/systemd-run --user --scope --quiet --collect \
      --unit="firefox-$$" \
      -p MemoryMax=50% -p MemorySwapMax=1G \
      ${firefoxWithPolicies}/bin/firefox "$@"
  '';

  # The launcher replaces bin/firefox; the .desktop file runs `firefox` from
  # PATH, so menus, keybindings and opened links all go through it.
  firefox = pkgs.symlinkJoin {
    name = "firefox-memory-limited";
    paths = [firefoxLauncher firefoxWithPolicies];
  };
in {
  home.packages = [
    firefox
    pkgs.google-chrome
    pkgs.vlc
  ];
}
